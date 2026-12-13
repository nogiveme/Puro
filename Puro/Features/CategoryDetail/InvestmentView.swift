import SwiftUI
import SwiftData

/// 屏 4：投资大类，全部 / 股票 / 基金；导航栏右侧切换投资账户。
struct InvestmentView: View {
    @Environment(AppRouter.self) private var router
    @Environment(QuoteStore.self) private var quoteStore
    @Environment(QuoteRefreshController.self) private var refreshController
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Query(sort: \InvestmentAccount.sortOrder) private var investmentAccounts: [InvestmentAccount]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = false

    @State private var filter: InvestmentFilter = .all
    @State private var editorTarget: AccountEditorTarget?
    @State private var selectedInvestmentAccount: String?
    @State private var showAccountManager = false
    @State private var showAddInvestment = false
    @State private var pendingEditAccount: AssetAccount?

    private var investments: [AssetAccount] {
        accounts.filter { !$0.isArchived && $0.category == .investment }
    }

    private var effectiveAccountName: String? {
        guard let selectedInvestmentAccount,
              investmentAccounts.contains(where: { $0.name == selectedInvestmentAccount })
        else { return nil }
        return selectedInvestmentAccount
    }

    private var scopedInvestments: [AssetAccount] {
        guard let effectiveAccountName else { return investments }
        return investments.filter { $0.investmentAccountName == effectiveAccountName }
    }

    private var filteredInvestments: [AssetAccount] {
        scopedInvestments.filter { filter.matches($0) }
    }

    private var total: Double {
        scopedInvestments.reduce(0) { $0 + $1.balance }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    AmountText(value: total, size: 40, hidden: amountsHidden)
                    Text("投资总市值")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.appSecondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)

                SegmentedTabs(items: InvestmentFilter.allCases, selection: $filter) { $0.title }

                if let message = quoteStore.errorMessage {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.appNegative)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(spacing: 10) {
                    ForEach(filteredInvestments) { account in
                        rowCard(account)
                    }
                }

                if filteredInvestments.isEmpty {
                    Text("暂无持仓，从右上角账户菜单添加投资标的")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.appSecondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                }
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .refreshable { [controller = refreshController] in
            await controller.refresh()
        }
        .appScreenBackground()
        .navigationTitle("投资")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                accountMenu
            }
        }
        .sheet(item: $editorTarget) { target in
            AccountEditorView(category: target.category, account: target.account)
                .presentationDetents([.large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
        .sheet(isPresented: $showAccountManager) {
            InvestmentAccountsView()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
        .sheet(isPresented: $showAddInvestment, onDismiss: openPendingEditor) {
            AddInvestmentView(initialAccountName: effectiveAccountName ?? "") { created in
                pendingEditAccount = created
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(Theme.Radius.sheet)
            .presentationBackground(Color.appBackground)
        }
    }

    private func openPendingEditor() {
        guard let account = pendingEditAccount else { return }
        pendingEditAccount = nil
        editorTarget = AccountEditorTarget(category: .investment, account: account)
    }

    // MARK: Account switcher

    private var accountMenu: some View {
        Menu {
            Button {
                selectedInvestmentAccount = nil
            } label: {
                Label(
                    "默认账户（全部）",
                    systemImage: effectiveAccountName == nil ? "checkmark" : "building.columns"
                )
            }

            ForEach(investmentAccounts) { account in
                Button {
                    selectedInvestmentAccount = account.name
                } label: {
                    Label(
                        account.name,
                        systemImage: effectiveAccountName == account.name
                            ? "checkmark"
                            : "building.columns"
                    )
                }
            }

            Divider()

            Button {
                showAddInvestment = true
            } label: {
                Label("添加投资标的…", systemImage: "plus")
            }

            Button {
                showAccountManager = true
            } label: {
                Label("管理投资账户…", systemImage: "gearshape")
            }
        } label: {
            HStack(spacing: 4) {
                Text(effectiveAccountName ?? "全部账户")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.appPrimaryText)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.appSecondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.appElevated, in: Capsule())
        }
    }

    // MARK: Rows

    private func sparklinePoints(for account: AssetAccount) -> [Double] {
        if let quote = quoteStore.quotes[account.ticker], quote.sparkline.count > 1 {
            return quote.sparkline
        }
        return SparklineSeries.points(
            ticker: account.ticker,
            changePercent: account.dayChangePercent
        )
    }

    private func rowCard(_ account: AssetAccount) -> some View {
        let tint = ChangePalette.tint(
            for: account.dayChangePercent,
            redUpGreenDown: redUpGreenDown
        )
        let accountLabel = account.investmentAccountName.isEmpty
            ? "默认账户"
            : account.investmentAccountName
        let subtitle = [account.ticker, accountLabel]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return Button {
            router.push(.investmentDetail(account.id))
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.name.isEmpty ? account.ticker : account.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(subtitle)
                        .font(.appNumber(11, weight: .regular))
                        .foregroundStyle(Color.appSecondaryText)
                        .lineLimit(1)
                    Text(account.subType.title)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.appSecondaryText)
                }

                Spacer(minLength: 4)

                SparklineView(points: sparklinePoints(for: account), color: tint)

                VStack(alignment: .trailing, spacing: 5) {
                    AmountText(
                        value: account.balance,
                        size: 16,
                        weight: .semibold,
                        hidden: amountsHidden
                    )
                    ChangeChip(
                        text: MoneyFormat.percent(account.dayChangePercent),
                        tint: tint,
                        font: .system(size: 11, weight: .semibold)
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCardStyle(radius: 18)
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
