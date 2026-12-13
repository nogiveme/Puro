import SwiftUI
import SwiftData

/// 屏 4：投资大类，全部 / 股票 / 基金 分段筛选。
struct InvestmentView: View {
    @Environment(AppRouter.self) private var router
    @Environment(QuoteStore.self) private var quoteStore
    @Environment(QuoteRefreshController.self) private var refreshController
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = false
    @State private var filter: InvestmentFilter = .all
    @State private var editorTarget: AccountEditorTarget?

    private var investments: [AssetAccount] {
        accounts.filter { !$0.isArchived && $0.category == .investment }
    }

    private var filteredInvestments: [AssetAccount] {
        investments.filter { filter.matches($0) }
    }

    private var total: Double {
        investments.reduce(0) { $0 + $1.balance }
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
                    Text(account.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                    Text(account.subType.title)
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
