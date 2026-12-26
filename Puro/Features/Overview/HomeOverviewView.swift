import SwiftUI
import SwiftData

/// 屏 1：首页净资产总览。
struct HomeOverviewView: View {
    @Environment(AppRouter.self) private var router
    @Environment(QuoteRefreshController.self) private var refreshController
    @Environment(ExchangeRateStore.self) private var exchangeRates
    @Environment(\.displayCurrency) private var money
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Query(sort: \DailySnapshot.day) private var snapshots: [DailySnapshot]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = false
    @AppStorage(SettingsKey.currencyCode) private var currency: AppCurrency = .cny
    private let initiallyExpanded: Bool

    init(showAllocation: Bool = false) {
        initiallyExpanded = showAllocation
    }

    var body: some View {
        let summary = LedgerEngine.summary(accounts: accounts, snapshots: snapshots)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                hero(summary)
                cards(summary)
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.top, 6)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .refreshable { [controller = refreshController, exchangeRates, currency] in
            async let rates: Void = exchangeRates.refresh(for: currency, force: true)
            await controller.refresh()
            await rates
        }
        .modifier(AllocationDrawer(initiallyExpanded: initiallyExpanded, shares: summary.shares))
        .appScreenBackground()
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text("净资产")
                .appFont(28, weight: .bold)
                .foregroundStyle(Color.appPrimaryText)

            Button {
                amountsHidden.toggle()
            } label: {
                Image(systemName: amountsHidden ? "eye.slash" : "eye")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.appTertiaryText)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(amountsHidden ? "显示金额" : "隐藏金额")

            Spacer()

            Button {
                router.push(.settings)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(onAccent)
                    .frame(width: 34, height: 34)
                    .background(accent, in: Circle())
                    .frame(width: 44, height: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
        }
    }

    // MARK: Hero

    private func hero(_ summary: PortfolioSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                router.push(.trend)
            } label: {
                AmountText(value: summary.netWorth, size: 44, hidden: amountsHidden)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看净资产走势")

            if snapshots.count > 1 && !amountsHidden {
                ChangeChip(
                    text: money.change(summary.dayChange, percent: summary.dayChangePercent),
                    tint: ChangePalette.tint(for: summary.dayChange, redUpGreenDown: redUpGreenDown)
                )
            }
            if currency != .cny && exchangeRates.refreshFailed {
                Text(exchangeRates.rate(for: currency).map { "汇率更新失败，沿用 \($0.date) 的汇率" }
                    ?? "未获取到 \(currency.rawValue) 汇率，暂以人民币显示")
                    .font(.caption)
                    .foregroundStyle(Color.appSecondaryText)
            }
        }
    }

    // MARK: Category cards

    private func cards(_ summary: PortfolioSummary) -> some View {
        VStack(spacing: 10) {
            ForEach(AssetCategory.allCases) { category in
                Button {
                    router.push(.category(category))
                } label: {
                    CategoryCard(
                        category: category,
                        amount: summary.total(for: category),
                        hidden: amountsHidden
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

#Preview {
    NavigationStack {
        HomeOverviewView()
    }
    .environment(AppRouter())
    .environment(QuoteRefreshController())
    .environment(ExchangeRateStore())
    .modelContainer(PreviewSeeder.previewContainer())
}
