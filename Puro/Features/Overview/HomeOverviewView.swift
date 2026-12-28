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
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = ChangePalette.defaultRedUpGreenDown
    @AppStorage(SettingsKey.currencyCode) private var currency: AppCurrency = .cny
    @Query(sort: \CustomAssetCategory.sortOrder) private var categories: [CustomAssetCategory]
    @State private var categoryEditor: CategoryEditRequest?
    private let initiallyExpanded: Bool

    private struct CategoryEditRequest: Identifiable {
        let id = UUID()
        var category: CustomAssetCategory?
    }

    init(showAllocation: Bool = false) {
        initiallyExpanded = showAllocation
    }

    var body: some View {
        let summary = LedgerEngine.summary(accounts: accounts, snapshots: snapshots, customCategories: categories)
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
        .sheet(item: $categoryEditor) { request in
            CategoryEditorView(category: request.category)
        }
    }

    // MARK: Header

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                title
                Spacer(minLength: 0)
                CaptureButton()
                headerActions
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    title
                    Spacer(minLength: 0)
                    headerActions
                }
                HStack {
                    CaptureButton()
                    Text("截图记账").appFont(14).foregroundStyle(Color.appSecondaryText)
                }
            }
        }
    }

    private var title: some View {
        HStack(spacing: 4) {
            Text("净资产")
                .appFont(28, weight: .bold)
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(1)
            Button { amountsHidden.toggle() } label: {
                Image(systemName: amountsHidden ? "eye.slash" : "eye")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.appTertiaryText)
                    .frame(width: 38, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(amountsHidden ? "显示金额" : "隐藏金额")
        }
    }

    private var headerActions: some View {
        HStack(spacing: 0) {
            Button { router.push(.settings) } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 23, weight: .regular))
                    .foregroundStyle(Color.appPrimaryText)
                    .frame(width: 34, height: 34)
                    .background(Color.appCard, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("设置")
            Button { categoryEditor = CategoryEditRequest() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(onAccent)
                    .frame(width: 34, height: 34)
                    .background(accent, in: Circle())
                    .frame(width: 44, height: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("新建资产类型")
        }
        .buttonStyle(.plain)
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
            ForEach(summary.shares) { item in
                Button { router.push(item.route) } label: {
                    CategoryCard(category: item.category, amount: item.total, hidden: amountsHidden,
                                 customTitle: item.customTitle, paletteIndex: item.paletteIndex)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let id = item.customCategoryID,
                       let category = categories.first(where: { $0.id == id && !$0.isArchived }) {
                        Button("编辑与排序", systemImage: "pencil") {
                            categoryEditor = CategoryEditRequest(category: category)
                        }
                    }
                }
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
