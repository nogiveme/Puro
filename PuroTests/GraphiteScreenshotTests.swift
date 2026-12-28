#if targetEnvironment(simulator)
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import Puro

/// 只截取测试窗口中的内存示例账本，不读取正式账户、系统通知或其他窗口。
@MainActor
final class GraphiteScreenshotTests: XCTestCase {
    private enum Screen: String, CaseIterable {
        case home, allocation, investment, trend, balance
    }

    func testGraphiteScreens() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let container = PreviewSeeder.previewContainer()
        let suite = "GraphiteScreens-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let variants: [(ColorScheme, AppFontSize, String)] = [
            (.light, .standard, "light"), (.dark, .standard, "dark"),
            (.light, .extraLarge, "extra-large")
        ]
        for (scheme, fontSize, mode) in variants {
            for screen in Screen.allCases {
                let view = screenView(screen)
                    .modelContainer(container)
                    .defaultAppStorage(defaults)
                    .environment(AppRouter())
                    .environment(QuoteStore())
                    .environment(QuoteRefreshController())
                    .environment(ExchangeRateStore(defaults: defaults))
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .environment(\.displayCurrency, DisplayCurrency(.cny))
                    .dynamicTypeSize(fontSize.resolved(system: .large))
                    .appTheme(.graphite)
                let window = UIWindow(windowScene: scene)
                window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
                window.rootViewController = UIHostingController(rootView: view)
                window.isHidden = false
                defer {
                    window.isHidden = true
                    window.rootViewController = nil
                }
                // 首次展示系统弹窗在较慢的模拟器上可能超过一秒。
                if screen == .balance {
                    for _ in 0..<80 {
                        if let sheet = window.rootViewController?.presentedViewController,
                           sheet.viewIfLoaded?.window != nil, !sheet.isBeingPresented,
                           sheet.transitionCoordinator == nil {
                            break
                        }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                }
                try await Task.sleep(for: .milliseconds(400))
                window.layoutIfNeeded()
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let attachment = XCTAttachment(data: try XCTUnwrap(image.pngData()), uniformTypeIdentifier: "public.png")
                attachment.name = "graphite-\(screen.rawValue)-\(mode)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @ViewBuilder
    private func screenView(_ screen: Screen) -> some View {
        NavigationStack {
            switch screen {
            case .home, .allocation, .balance:
                HomeOverviewView(showAllocation: screen == .allocation)
            case .investment:
                InvestmentView()
            case .trend:
                TrendAndReportView()
            }
        }
        .sheet(isPresented: .constant(screen == .balance)) {
            QuickActionSheet(initialMode: .updateBalance)
                .presentationDetents([.fraction(0.9), .large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
    }
}
#endif
