import Observation

/// 全 App 唯一的路由与弹窗状态。
@MainActor
@Observable
final class AppRouter {
    var path: [Route] = []
    var quickAction: QuickActionMode?

    func push(_ route: Route) {
        path.append(route)
    }

    func presentQuickAction(_ mode: QuickActionMode) {
        quickAction = mode
    }

    func popToRoot() {
        path.removeAll()
    }
}
