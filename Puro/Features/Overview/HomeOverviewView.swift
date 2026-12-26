import SwiftUI
import SwiftData

/// 屏 1：首页净资产总览。
struct HomeOverviewView: View {
    @Environment(AppRouter.self) private var router
    @Environment(QuoteStore.self) private var quoteStore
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
    @State private var showAllocation: Bool
    @State private var newAccount: AccountEditorTarget?

    init(showAllocation: Bool = false) {
        _showAllocation = State(initialValue: showAllocation)
    }

    private var activeAccounts: [AssetAccount] {
        accounts.filter { !$0.isArchived }
    }

    private var summary: PortfolioSummary {
        LedgerEngine.summary(accounts: activeAccounts, snapshots: snapshots)
    }

    private var hasHistory: Bool { snapshots.count > 1 }

    private var changeTint: Color {
        ChangePalette.tint(for: summary.dayChange, redUpGreenDown: redUpGreenDown)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                hero
                cards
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: AllocationDrawer.handleHeight)
        }
        .accessibilityHidden(showAllocation)
        .overlay {
            AllocationDrawer(isExpanded: $showAllocation, segments: allocationSegments)
        }
        .sheet(item: $newAccount) { target in
            AccountEditorView(category: target.category, account: nil)
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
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
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.appSecondaryText)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")

            if activeAccounts.isEmpty {
                Menu {
                    ForEach(AssetCategory.allCases) { category in
                        Button(category.title) {
                            newAccount = AccountEditorTarget(category: category, account: nil)
                        }
                    }
                } label: { addIcon }
                .accessibilityLabel("添加账户")
            } else {
                Button {
                    router.presentQuickAction(.updateBalance)
                } label: { addIcon }
                .buttonStyle(.plain)
                .accessibilityLabel("记一笔")
            }
        }
    }

    private var addIcon: some View {
        Image(systemName: "plus")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(onAccent)
            .frame(width: 34, height: 34)
            .background(accent, in: Circle())
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                router.push(.trend)
            } label: {
                AmountText(value: summary.netWorth, size: 44, hidden: amountsHidden)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看净资产走势")

            if hasHistory && !amountsHidden {
                ChangeChip(
                    text: money.change(summary.dayChange, percent: summary.dayChangePercent),
                    tint: changeTint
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

    private var cards: some View {
        let summary = self.summary
        return VStack(spacing: 10) {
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

    private var allocationSegments: [AllocationDrawer.Segment] {
        let totals = summary
        return AssetCategory.allCases.compactMap { category in
            guard totals.total(for: category) > 0 else { return nil }
            return AllocationDrawer.Segment(
                id: category.rawValue,
                color: category.colors.stripe,
                value: totals.total(for: category)
            )
        }
    }
}

#Preview {
    NavigationStack {
        HomeOverviewView()
    }
    .environment(AppRouter())
    .environment(QuoteStore())
    .environment(QuoteRefreshController())
    .environment(ExchangeRateStore())
    .modelContainer(PreviewSeeder.previewContainer())
}
