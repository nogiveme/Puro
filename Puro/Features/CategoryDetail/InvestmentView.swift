import SwiftUI
import SwiftData

/// 屏 4：投资大类，全部 / 股票 / 基金 分段筛选。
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

                investmentSwitcher

                SegmentedTabs(items: InvestmentFilter.allCases, selection: $filter) { $0.title }

                if let message = quoteStore.errorMessage {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.appNegative)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                SectionCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(filteredInvestments) { account in
                            row(account)
                            if account.id != filteredInvestments.last?.id {
                                SettingsDivider()
                            }
                        }
                        if filteredInvestments.isEmpty {
                            Text("暂无匹配的持仓")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.appSecondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 36)
                        }
                    }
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
                Button {
                    editorTarget = AccountEditorTarget(category: .investment, account: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AssetCategory.investment.tint)
                }
                .accessibilityLabel("新增持仓")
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
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
    }

    private var investmentSwitcher: some View {
        HStack {
            Spacer()
            Menu {
                Button {
                    selectedInvestmentAccount = nil
                } label: {
                    Label(
                        "默认账户（显示全部）",
                        systemImage: effectiveAccountName == nil ? "checkmark" : "building.columns"
                    )
                }

                ForEach(investmentAccounts) { account in
                    Button {
                        selectedInvestmentAccount = account.name
                    } label: {
                        Label(
                            account.name,
                            systemImage: effectiveAccountName == account.name ? "checkmark" : "building.columns"
                        )
                    }
                }

                Divider()

                Button {
                    showAccountManager = true
                } label: {
                    Label("管理投资账户…", systemImage: "gearshape")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "building.columns.fill")
                        .font(.system(size: 12, weight: .medium))
                    Text(effectiveAccountName ?? "默认账户")
                        .font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(AssetCategory.investment.tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.appElevated, in: Capsule())
            }
            Spacer()
        }
    }

    private func sparklinePoints(for account: AssetAccount) -> [Double] {
        if let quote = quoteStore.quotes[account.ticker], quote.sparkline.count > 1 {
            return quote.sparkline
        }
        return SparklineSeries.points(
            ticker: account.ticker,
            changePercent: account.dayChangePercent
        )
    }

    private func row(_ account: AssetAccount) -> some View {
        let tint = ChangePalette.tint(
            for: account.dayChangePercent,
            redUpGreenDown: redUpGreenDown
        )
        return Button {
            router.push(.investmentDetail(account.id))
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    if !account.ticker.isEmpty {
                        Text(account.ticker)
                            .font(.appNumber(11, weight: .regular))
                            .foregroundStyle(Color.appSecondaryText)
                    }
                    Text(account.name.isEmpty ? account.ticker : account.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                    Text(
                        account.investmentAccountName.isEmpty
                            ? account.subType.title
                            : "\(account.subType.title) · \(account.investmentAccountName)"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)
                }

                Spacer(minLength: 8)

                SparklineView(points: sparklinePoints(for: account), color: tint)

                VStack(alignment: .trailing, spacing: 5) {
                    AmountText(value: account.balance, size: 16, weight: .semibold, hidden: amountsHidden)
                    ChangeChip(
                        text: MoneyFormat.percent(account.dayChangePercent),
                        tint: tint,
                        font: .system(size: 11, weight: .semibold)
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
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
                Label("编辑账户", systemImage: "pencil")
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
