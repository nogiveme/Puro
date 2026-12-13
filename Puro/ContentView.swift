import SwiftUI
import SwiftData

/// 根视图：NavigationStack + 全局路由 + 快捷操作弹窗。
struct ContentView: View {
    @State private var router = AppRouter()
    @State private var quoteStore = QuoteStore()
    @State private var refreshController = QuoteRefreshController()
    @State private var privacyManager = PrivacyManager()
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKey.appearanceMode) private var appearanceRaw: String = AppearanceMode.system.rawValue
    @AppStorage(SettingsKey.accentTheme) private var accentRaw: String = AccentTheme.purple.rawValue

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    private var accent: AccentTheme {
        AccentTheme(rawValue: accentRaw) ?? .purple
    }

    var body: some View {
        NavigationStack(path: $router.path) {
            HomeOverviewView()
                .navigationDestination(for: Route.self) { route in
                    destination(for: route)
                }
        }
        .blur(radius: privacyManager.isLocked ? 18 : 0)
        .overlay {
            if privacyManager.isLocked {
                PrivacyOverlayView(manager: privacyManager)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: privacyManager.isLocked)
        .environment(router)
        .environment(quoteStore)
        .environment(privacyManager)
        .environment(refreshController)
        .environment(\.appAccent, accent.color)
        .tint(accent.color)
        .preferredColorScheme(appearance.colorScheme)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .sheet(item: $router.quickAction) { mode in
            QuickActionSheet(initialMode: mode)
                .presentationDetents([.fraction(0.9), .large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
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
        case .recurringRules:
            RecurringRulesView()
        case .groups:
            GroupsView()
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
