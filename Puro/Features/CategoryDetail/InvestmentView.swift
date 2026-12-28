import SwiftUI
import SwiftData

struct InvestmentView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppRouter.self) private var router
    @Environment(QuoteStore.self) private var quoteStore
    @Environment(QuoteRefreshController.self) private var refreshController
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Query(sort: \InvestmentAccount.sortOrder) private var investmentAccounts: [InvestmentAccount]
    @Query(sort: \AssetGroup.sortOrder) private var allGroups: [AssetGroup]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = ChangePalette.defaultRedUpGreenDown

    @State private var viewportHeight: CGFloat = 0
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                let positions = scopedInvestments
                CategoryPager(items: InvestmentFilter.allCases, selection: $filter, spacing: 2, title: { $0.title }) { page in
                    holdingsPage(positions.filter { page.matches($0) })
                }
            }
            .frame(minHeight: max(0, viewportHeight - 32), alignment: .top)
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.vertical, 16)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in
            viewportHeight = height
        }
        .scrollIndicators(.hidden)
        .refreshable { [controller = refreshController] in await controller.refresh() }
        .appScreenBackground()
        .navigationTitle("投资理财")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { NavigationBackButton(label: "资产") }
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
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text("持仓市值").appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                AmountText(value: scopedInvestments.reduce(0) { $0 + $1.balance }, style: .hero, hidden: amountsHidden)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { begin(.browse) } label: {
                HStack(spacing: 5) {
                    Text(name(of: selected)).appFont(.subheadline).lineLimit(1)
                    Image(systemName: "chevron.down").appSymbol(.disclosure)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func holdingsPage(_ items: [AssetAccount]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let message = quoteStore.errorMessage {
                Text(message).appFont(.footnote).foregroundStyle(Color.appNegative)
            }
            if let selected {
                groupedHoldings(in: selected, items: items)
            } else {
                aggregate(items)
            }
            if items.isEmpty && !allGroups.contains(where: { $0.scopeKey == selected?.key }) {
                Text("暂无持仓，可在下方添加投资标的")
                    .appFont(.subheadline)
                    .foregroundStyle(Color.appSecondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            }
            actions
        }
    }

    @ViewBuilder private func aggregate(_ filtered: [AssetAccount]) -> some View {
        let grouped = Dictionary(grouping: filtered, by: { owner(of: $0) })
        ForEach(owners) { scope in
            if let items = grouped[scope], !items.isEmpty {
                VStack(spacing: 0) {
                    Button { selected = scope } label: {
                        HStack {
                            ValueRow(
                                label: Text(name(of: scope)).appFont(.sectionTitle),
                                value: AmountText(
                                    value: items.reduce(0) { $0 + $1.balance },
                                    style: .subtotal, hidden: amountsHidden
                                )
                            )
                            Image(systemName: "chevron.right").appSymbol(.disclosure)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    holdings(items)
                }
            }
        }
        if let unassigned = grouped[nil], !unassigned.isEmpty {
            Text("待核对归属 · 编辑持仓选择账户").appFont(.footnote)
            holdings(unassigned)
        }
    }

    private func groupedHoldings(in scope: GroupScope, items: [AssetAccount]) -> some View {
        GroupSections(scope: scope, accounts: items, onAdd: { begin(.add, groupID: $0) }) { items in
            if !items.isEmpty { holdings(items) }
        }
    }

    private func holdings(_ items: [AssetAccount]) -> some View {
        SectionCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(items) { account in
                    rowCard(account)
                    if account.id != items.last?.id { Divider().padding(.horizontal, 14) }
                }
            }
        }
    }

    private var actions: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Menu {
                Button("添加投资标的", systemImage: "magnifyingglass") { begin(.add) }
                Button("手动录入持仓", systemImage: "square.and.pencil") { begin(.manual) }
                Button("识别持仓截图", systemImage: "text.viewfinder") { router.push(.capture) }
            } label: {
                WalletActionLabel(title: "新增持仓", symbol: "plus", primary: true)
            }
            Menu {
                Button("管理分组", systemImage: "folder") { begin(.groups) }
                Button("管理投资账户", systemImage: "building.columns") { showAccountManager = true }
            } label: {
                WalletActionLabel(title: "管理", symbol: "slider.horizontal.3", primary: false)
            }
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .padding(.top, 4)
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
        let ratio = account.holdingReturnPercent
        let tint = ratio.map { ChangePalette.tint(for: $0, redUpGreenDown: redUpGreenDown) }
            ?? Color.appSecondaryText
        let name = Text(account.name.isEmpty ? account.ticker : account.name)
            .appFont(.subheadline)
            .foregroundStyle(Color.appPrimaryText)
        let amount = AmountText(value: account.balance, style: .row, hidden: amountsHidden)
        let change = ChangeChip(text: MoneyFormat.holdingReturn(ratio),
                                tint: tint, compact: !typeSize.isAccessibilitySize)
            .accessibilityHint("持仓盈亏率")

        return Button {
            router.push(.investmentDetail(account.id))
        } label: {
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: 10) {
                        name.lineLimit(1).frame(minWidth: 60, idealWidth: 60, maxWidth: .infinity, alignment: .leading)
                        amount.fixedSize()
                        change
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    name
                    ValueRow(label: amount, value: change)
                }
                .padding(.vertical, 8)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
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
