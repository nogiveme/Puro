import SwiftUI
import SwiftData

struct InvestmentView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayCurrency) private var money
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
    @State private var collapsedAccounts = Set<GroupScope>()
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
        .onChange(of: filter) { _, _ in collapsedAccounts.removeAll() }
        .onChange(of: selected) { _, _ in collapsedAccounts.removeAll() }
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

    private func aggregate(_ filtered: [AssetAccount]) -> some View {
        let grouped = Dictionary(grouping: filtered, by: { owner(of: $0) })
        return VStack(alignment: .leading, spacing: 20) {
            ForEach(owners) { scope in
                if let items = grouped[scope], !items.isEmpty {
                    accountSection(scope, items: items)
                }
            }
            if let unassigned = grouped[nil], !unassigned.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("待核对归属 · 编辑持仓选择账户").appFont(.footnote)
                    holdings(unassigned)
                }
            }
        }
        .padding(.top, 5)
    }

    private func accountSection(_ scope: GroupScope, items: [AssetAccount]) -> some View {
        let collapsed = collapsedAccounts.contains(scope)
        return VStack(spacing: 0) {
            Button {
                if collapsed { collapsedAccounts.remove(scope) }
                else { collapsedAccounts.insert(scope) }
            } label: {
                ValueRow(
                    label: HStack(spacing: 5) {
                        Text(name(of: scope)).appFont(.sectionTitle)
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .appSymbol(.disclosure)
                            .foregroundStyle(Color.appSecondaryText)
                    },
                    value: Group {
                        if collapsed || items.count > 1 {
                            Text(money.formatted(amountsHidden ? 0 : items.reduce(0) { $0 + $1.balance }))
                                .appNumber(.secondary)
                                .foregroundStyle(Color.appSecondaryText)
                                .privateAmount(hidden: amountsHidden)
                        }
                    }
                )
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(collapsed ? "已折叠" : "已展开")
            .contextMenu {
                Button("查看此账户", systemImage: "building.columns") { selected = scope }
            }
            if !collapsed { holdings(items) }
        }
    }

    private func groupedHoldings(in scope: GroupScope, items: [AssetAccount]) -> some View {
        GroupSections(scope: scope, accounts: items, onAdd: { begin(.add, groupID: $0) }) { items in
            if !items.isEmpty { holdings(items) }
        }
    }

    private func holdings(_ items: [AssetAccount]) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { account in
                rowCard(account)
                if account.id != items.last?.id { Divider().padding(.horizontal, 16) }
            }
        }
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
        Button {
            router.push(.investmentDetail(account.id))
        } label: {
            InvestmentHoldingRow(account: account, hidden: amountsHidden, redUp: redUpGreenDown)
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

struct InvestmentHoldingRow: View {
    let account: AssetAccount
    let hidden: Bool
    let redUp: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    identity
                    ValueRow(label: amount, value: change)
                }
            } else {
                HStack(spacing: 9) {
                    identity
                        .frame(minWidth: 84, maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 4) {
                        amount
                        change
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(account.holdingDisplayName)
                .appFont(.body)
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            Text(holdingSubtitle)
                .appFont(.footnote)
                .monospacedDigit()
                .foregroundStyle(Color.appSecondaryText)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        }
        .multilineTextAlignment(.leading)
    }

    private var holdingSubtitle: String {
        guard HoldingsMarket.isETFFeeder(account.name) else { return account.displaySubtitle }
        let suffix = account.name.trimmingCharacters(in: .whitespacesAndNewlines).suffix(1).uppercased()
        let shareClass = ["A", "B", "C", "E", "I", "Y"].contains(suffix) ? suffix : ""
        let type = "ETF联接" + shareClass
        return account.ticker.isEmpty ? type : "\(account.ticker) · \(type)"
    }

    private var amount: some View {
        // 遮罩下使用固定占位值，避免超长金额或盈亏率改变排版。
        AmountText(value: hidden ? 0 : account.balance, style: .row, hidden: hidden)
    }

    private var change: some View {
        let ratio = hidden ? nil : account.holdingReturnPercent
        let tint = ratio.map { ChangePalette.tint(for: $0, redUpGreenDown: redUp) } ?? Color.appSecondaryText
        let text = MoneyFormat.holdingReturn(ratio)
        return Text(text)
            .appNumber(.secondary)
            .foregroundStyle(tint)
            .accessibilityLabel("持仓盈亏率 \(text)")
            .privateAmount(width: 48, hidden: hidden)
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
