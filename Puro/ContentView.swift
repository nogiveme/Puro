import SwiftUI
import SwiftData

/// 根视图：NavigationStack + 全局路由 + 快捷操作弹窗。
struct ContentView: View {
    @State private var router = AppRouter()
    @State private var quoteStore = QuoteStore()
    @State private var refreshController = QuoteRefreshController()
    @State private var exchangeRates = ExchangeRateStore()
    @State private var privacyManager = PrivacyManager()
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var systemFontSize
    @AppStorage(SettingsKey.appearanceMode) private var appearance: AppearanceMode = .system
    @AppStorage(SettingsKey.accentTheme) private var accentRaw: String?
    @AppStorage(SettingsKey.fontSize) private var fontSize: AppFontSize = .system
    @AppStorage(SettingsKey.currencyCode) private var currency: AppCurrency = .cny

    private var displayCurrency: DisplayCurrency {
        DisplayCurrency(currency, rate: exchangeRates.rate(for: currency)?.rate)
    }

    var body: some View {
        NavigationStack(path: $router.path) {
            HomeOverviewView()
                .navigationDestination(for: Route.self) { route in
                    destination(for: route)
                }
        }
        .allowsHitTesting(!privacyManager.isLocked)
        .accessibilityHidden(privacyManager.isLocked)
        .blur(radius: privacyManager.isLocked ? 18 : 0)
        .overlay {
            if scenePhase != .active && router.path.contains(.capture) {
                Color.appBackground.ignoresSafeArea()
            } else if privacyManager.isLocked {
                PrivacyOverlayView(manager: privacyManager)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: privacyManager.isLocked)
        .environment(router)
        .environment(quoteStore)
        .environment(privacyManager)
        .environment(refreshController)
        .sheet(item: $router.quickAction) { mode in
            QuickActionSheet(initialMode: mode)
                .presentationDetents([.fraction(0.9), .large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
        .environment(exchangeRates)
        .environment(\.displayCurrency, displayCurrency)
        .dynamicTypeSize(fontSize.resolved(system: systemFontSize))
        .appTheme(.stored(accentRaw))
        .preferredColorScheme(appearance.colorScheme)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .task(id: scenePhase == .active ? currency : nil) {
            if scenePhase == .active {
                await exchangeRates.refresh(for: currency)
            }
        }
        .onAppear {
            refreshController.attach(quoteStore: quoteStore, context: modelContext)
            privacyManager.prepareForLaunch()
        }
        .onChange(of: scenePhase) { _, newPhase in
            privacyManager.handleScenePhase(newPhase)
        }
        .onChange(of: privacyManager.isLocked) { _, locked in
            if locked {
                router.quickAction = nil
            }
        }
    }

    @ViewBuilder
    private func destination(for route: Route) -> some View {
        switch route {
        case .category(let category):
            switch category {
            case .investment:
                InvestmentView()
            case .liquid:
                LiquidAssetsView()
            default:
                GenericCategoryView(category: category)
            }
        case .investmentDetail(let accountID):
            InvestmentDetailView(accountID: accountID)
        case .allocation:
            AllocationView()
        case .trend:
            TrendAndReportView()
        case .settings:
            SettingsView()
        case .capture:
            CaptureHubView()
        case .recurringRules:
            RecurringRulesView()
        case .customCategory(let id):
            GenericCategoryView(category: .fixed, customCategoryID: id)
        }
    }
}

#Preview("Light") {
    ContentView()
        .modelContainer(PreviewSeeder.previewContainer())
}

#Preview("Dark") {
    ContentView()
        .modelContainer(PreviewSeeder.previewContainer())
        .preferredColorScheme(.dark)
}
