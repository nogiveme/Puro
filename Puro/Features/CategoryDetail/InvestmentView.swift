import SwiftUI
import SwiftData

struct InvestmentView: View {
    @Environment(AppRouter.self) private var router
    @Environment(QuoteStore.self) private var quoteStore
    @Environment(QuoteRefreshController.self) private var refreshController
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Query(sort: \InvestmentAccount.sortOrder) private var investmentAccounts: [InvestmentAccount]
    @Query(sort: \AssetGroup.sortOrder) private var allGroups: [AssetGroup]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = ChangePalette.defaultRedUpGreenDown

    @State private var filter: InvestmentFilter = .all
    @State private var editorTarget: AccountEditorTarget?
    @State private var selected: GroupScope?
    @State private var showAccountManager = false
    @State private var showAddInvestment = false
    @State private var pendingEditAccount: AssetAccount?
    @State private var groupManagement: GroupScope?
    @State private var picking: Action?
    @State private var pendingAction: Action?
    @State private var addToGroup: UUID?

    private enum Action: Int, Identifiable {
        case browse, add, manual, groups
        var id: Int { rawValue }
    }

    private var owners: [GroupScope] {
        [GroupScope(category: .investment)] + investmentAccounts.map {
            GroupScope(category: .investment, investmentAccountID: $0.id)
        }
    }

    private func name(of scope: GroupScope?) -> String {
        guard let scope else { return "全部账户" }
        guard let id = scope.investmentAccountID else { return "默认账户" }
        return investmentAccounts.first(where: { $0.id == id })?.name ?? "待核对账户"
    }

    private func owner(of account: AssetAccount) -> GroupScope? {
        if let scope = account.groupScope {
            if let id = scope.investmentAccountID, !investmentAccounts.contains(where: { $0.id == id }) {
                return nil
            }
            return scope
        }
        let matches = investmentAccounts.filter { $0.name == account.investmentAccountName }
        guard matches.count == 1 else { return nil }
        return GroupScope(category: .investment, investmentAccountID: matches[0].id)
    }

    private var scopedInvestments: [AssetAccount] {
        accounts.filter { !$0.isArchived && $0.category == .investment && (selected == nil || owner(of: $0) == selected) }
    }

    private var filtered: [AssetAccount] { scopedInvestments.filter { filter.matches($0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                SegmentedTabs(items: InvestmentFilter.allCases, selection: $filter) { $0.title }
                if let message = quoteStore.errorMessage {
                    Text(message).font(.footnote).foregroundStyle(Color.appNegative)
                }
                if let selected {
                    groupedHoldings(in: selected)
                } else {
                    aggregate
                }
                if filtered.isEmpty && !allGroups.contains(where: { $0.scopeKey == selected?.key }) {
                    Text("暂无持仓，可在下方添加投资标的")
                        .appFont(14)
                        .foregroundStyle(Color.appSecondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                }
                actions
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
        .refreshable { [controller = refreshController] in await controller.refresh() }
        .appScreenBackground()
        .navigationTitle("投资")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { NavigationBackButton(label: "") }
            ToolbarItem(placement: .topBarTrailing) {
                Button { begin(.groups) } label: {
                    Image(systemName: "folder")
                        .foregroundStyle(Color.appPrimaryText)
                        .frame(width: 36, height: 36)
                        .background(Color.appCard, in: Circle())
                }
                .accessibilityLabel("管理分组")
            }
        }
        .sheet(item: $editorTarget) { target in
            AccountEditorView(
                category: .investment, account: target.account,
                initialInvestmentAccount: selected?.investmentAccountID == nil ? "" : name(of: selected),
                initialGroupID: target.initialGroupID, initialInvestmentAccountID: selected?.investmentAccountID
            )
            .presentationCornerRadius(Theme.Radius.sheet)
        }
        .sheet(item: $picking, onDismiss: finishPicking) { action in picker(action) }
        .sheet(item: $groupManagement) { scope in GroupsView(scope: scope) }
        .sheet(isPresented: $showAccountManager) { InvestmentAccountsView() }
        .sheet(isPresented: $showAddInvestment, onDismiss: openPendingEditor) {
            AddInvestmentView(initialAccountName: selected?.investmentAccountID == nil ? "" : name(of: selected),
                              initialAccountID: selected?.investmentAccountID, initialGroupID: addToGroup) { created in
                pendingEditAccount = created
            }
            .presentationCornerRadius(Theme.Radius.sheet)
        }
        .onChange(of: owners) { _, available in
            if let selected, !available.contains(selected) { self.selected = nil }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Button { begin(.browse) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "building.columns")
                        Text(name(of: selected)).appFont(15, weight: .semibold)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.appCard, in: Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                Text("投资账户").font(.footnote).foregroundStyle(Color.appSecondaryText)
            }
            .padding(.bottom, 12)
            AmountText(value: scopedInvestments.reduce(0) { $0 + $1.balance }, size: 38, hidden: amountsHidden)
            Text("持仓市值").font(.footnote).foregroundStyle(Color.appSecondaryText)
        }
    }

    @ViewBuilder private var aggregate: some View {
        let grouped = Dictionary(grouping: filtered, by: { owner(of: $0) })
        ForEach(owners) { scope in
            if let items = grouped[scope], !items.isEmpty {
                VStack(spacing: 10) {
                    Button { selected = scope } label: {
                        HStack {
                            Text(name(of: scope)).appFont(15, weight: .semibold)
                            Spacer()
                            AmountText(value: items.reduce(0) { $0 + $1.balance }, size: 15,
                                       weight: .medium, hidden: amountsHidden)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                    holdings(items)
                }
            }
        }
        if let unassigned = grouped[nil], !unassigned.isEmpty {
            Text("待核对归属 · 编辑持仓选择账户").font(.footnote)
            holdings(unassigned)
        }
    }

    private func groupedHoldings(in scope: GroupScope) -> some View {
        GroupSections(scope: scope, accounts: filtered, onAdd: { begin(.add, groupID: $0) }) { items in
            if !items.isEmpty { holdings(items) }
        }
    }

    private func holdings(_ items: [AssetAccount]) -> some View {
        SectionCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(items) { account in
                    rowCard(account)
                    if account.id != items.last?.id { Divider().padding(.leading, 14) }
                }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 14) {
            SettingsCard {
                Button { begin(.groups) } label: {
                    SettingsRow(symbol: "folder", title: "管理分组") { SettingsDisclosure() }
                }
            }
            SettingsCard {
                Menu {
                    Button("添加投资标的", systemImage: "magnifyingglass") { begin(.add) }
                    Button("手动录入持仓", systemImage: "square.and.pencil") { begin(.manual) }
                    Button("识别持仓截图", systemImage: "text.viewfinder") { router.push(.capture) }
                } label: {
                    SettingsRow(symbol: "plus", title: "新增持仓") { SettingsDisclosure() }
                }
                SettingsDivider()
                Button { showAccountManager = true } label: {
                    SettingsRow(symbol: "building.columns", title: "管理投资账户") { SettingsDisclosure() }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func picker(_ action: Action) -> some View {
        NavigationStack {
            List {
                if action == .browse {
                    Section("汇总") { option(nil, action: action) }
                }
                Section("账户") {
                    ForEach(owners) { scope in option(scope, action: action) }
                }
            }
            .navigationTitle(action == .browse ? "投资账户" : "先选择归属账户")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { picking = nil }
                }
            }
        }
    }

    private func option(_ scope: GroupScope?, action: Action) -> some View {
        Button {
            selected = scope
            pendingAction = action == .browse ? nil : action
            picking = nil
        } label: {
            HStack {
                Label(name(of: scope), systemImage: scope == nil ? "square.stack" : "building.columns")
                Spacer()
                if selected == scope { Image(systemName: "checkmark.circle.fill") }
            }
        }
    }

    private func begin(_ action: Action, groupID: UUID? = nil) {
        guard action != .browse, let selected else { picking = action; return }
        switch action {
        case .browse: break
        case .groups: groupManagement = selected
        case .manual: editorTarget = AccountEditorTarget(category: .investment, account: nil, initialGroupID: groupID)
        case .add:
            addToGroup = groupID
            showAddInvestment = true
        }
    }

    private func finishPicking() {
        if let pendingAction {
            self.pendingAction = nil
            begin(pendingAction)
        }
    }

    private func openPendingEditor() {
        guard let account = pendingEditAccount else { return }
        pendingEditAccount = nil
        selected = owner(of: account)
        editorTarget = AccountEditorTarget(category: .investment, account: account)
    }

    // MARK: Rows

    private func rowCard(_ account: AssetAccount) -> some View {
        let tint = ChangePalette.tint(
            for: account.dayChangePercent,
            redUpGreenDown: redUpGreenDown
        )

        return Button {
            router.push(.investmentDetail(account.id))
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.name.isEmpty ? account.ticker : account.name)
                        .appFont(16, weight: .semibold)
                        .foregroundStyle(Color.appPrimaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(account.ticker.isEmpty ? account.subType.title : account.ticker)
                        .appNumber(11, weight: .regular)
                        .foregroundStyle(Color.appSecondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let points = quoteStore.quote(for: account)?.sparkline, points.count > 1 {
                    SparklineView(points: points, color: tint)
                }

                VStack(alignment: .trailing, spacing: 5) {
                    AmountText(
                        value: account.balance,
                        size: 16,
                        weight: .semibold,
                        hidden: amountsHidden
                    )
                    ChangeChip(
                        text: account.holdingCheckedAt != nil && account.quoteFetchedAt == nil
                            ? "待刷新" : MoneyFormat.percent(account.dayChangePercent),
                        tint: tint,
                        size: 11
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                editorTarget = AccountEditorTarget(
                    category: .investment,
                    account: account
                )
            } label: {
                Label("编辑持仓", systemImage: "pencil")
            }
        }
    }
}

#Preview {
    NavigationStack {
        InvestmentView()
    }
    .environment(AppRouter())
    .environment(QuoteStore())
    .environment(QuoteRefreshController())
    .modelContainer(PreviewSeeder.previewContainer())
}
