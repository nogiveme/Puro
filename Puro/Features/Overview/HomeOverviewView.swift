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
    @Environment(PrivacyManager.self) private var privacy: PrivacyManager?
    @ScaledMetric(relativeTo: .subheadline) private var labelHeight: CGFloat = 20
    @State private var expanded: Bool
    @State private var presentingAllocation = false
    @State private var pending: HomeAction?
    @State private var editing = false
    private let allocationEnabled: Bool

    private enum HomeAction {
        case navigate(Route)
        case edit(CategoryEditRequest)
    }

    private var canPresent: Bool {
        allocationEnabled && pending == nil && AllocationDrawerLayout.canPresent(
            atRoot: router.path.isEmpty, locked: privacy?.isLocked == true,
            hasOtherSheet: editing || router.quickAction != nil
        )
    }

    // 首页和图表共用同一出口，等系统完成 dismiss 后再切换展示层。
    private func request(_ action: HomeAction) {
        guard pending == nil else { return }
        pending = action
        if presentingAllocation {
            presentingAllocation = false
        } else {
            finishDismissal()
        }
    }

    private func finishDismissal() {
        expanded = false
        defer { pending = nil }
        guard privacy?.isLocked != true, router.path.isEmpty else { return }
        switch pending {
        case .navigate(let route): router.push(route)
        case .edit(let request):
            editing = true
            categoryEditor = request
        case nil: break
        }
    }

    private struct CategoryEditRequest: Identifiable {
        let id = UUID()
        var category: CustomAssetCategory?
    }

    init(showAllocation: Bool = false, allocationEnabled: Bool = true) {
        _expanded = State(initialValue: showAllocation)
        self.allocationEnabled = allocationEnabled
    }

    var body: some View {
        let handleHeight = AllocationDrawerLayout.handleHeight(labelHeight: labelHeight)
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: handleHeight)
        }
        .onChange(of: canPresent, initial: true) { _, allowed in
            presentingAllocation = allowed
        }
        .sheet(isPresented: $presentingAllocation, onDismiss: finishDismissal) {
            AllocationSheet(segments: summary.shares.filter { $0.total > 0 },
                            handleHeight: handleHeight, expanded: $expanded) { route in
                request(.navigate(route))
            }
        }
        .appScreenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $categoryEditor, onDismiss: { editing = false }) { request in
            CategoryEditorView(category: request.category)
        }
    }

    // MARK: Header

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                title
                Spacer(minLength: 0)
                CaptureButton { request(.navigate(.capture)) }
                headerActions
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    title
                    Spacer(minLength: 0)
                    headerActions
                }
                HStack {
                    CaptureButton { request(.navigate(.capture)) }
                    Text("截图记账").appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                }
            }
        }
    }

    private var title: some View {
        HStack(spacing: 4) {
            Text("净资产")
                .appFont(.largeTitle)
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(1)
            Button { amountsHidden.toggle() } label: {
                Image(systemName: amountsHidden ? "eye.slash" : "eye")
                    .appSymbol(.toolbar)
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
            Button { request(.navigate(.settings)) } label: {
                Image(systemName: "gearshape")
                    .appSymbol(.action)
                    .foregroundStyle(Color.appPrimaryText)
                    .frame(width: 34, height: 34)
                    .background(Color.appCard, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("设置")
            Button { request(.edit(CategoryEditRequest())) } label: {
                Image(systemName: "plus")
                    .appSymbol(.action)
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
                request(.navigate(.trend))
            } label: {
                AmountText(value: summary.netWorth, style: .hero, hidden: amountsHidden)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看净资产走势")

            if snapshots.count > 1 {
                ChangeChip(
                    text: money.formatted(summary.dayChange, signed: true),
                    tint: ChangePalette.tint(for: summary.dayChange, redUpGreenDown: redUpGreenDown),
                    percent: MoneyFormat.percent(summary.dayChangePercent)
                )
            }
            if currency != .cny && exchangeRates.refreshFailed {
                Text(exchangeRates.rate(for: currency).map { "汇率更新失败，沿用 \($0.date) 的汇率" }
                    ?? "未获取到 \(currency.rawValue) 汇率，暂以人民币显示")
                    .appFont(.caption)
                    .foregroundStyle(Color.appSecondaryText)
            }
        }
    }

    // MARK: Category cards

    private func cards(_ summary: PortfolioSummary) -> some View {
        VStack(spacing: 10) {
            ForEach(summary.shares) { item in
                Button { request(.navigate(item.route)) } label: {
                    CategoryCard(category: item.category, amount: item.total, hidden: amountsHidden,
                                 customTitle: item.customTitle, paletteIndex: item.paletteIndex)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let id = item.customCategoryID,
                       let category = categories.first(where: { $0.id == id && !$0.isArchived }) {
                        Button("编辑与排序", systemImage: "pencil") {
                            request(.edit(CategoryEditRequest(category: category)))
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
