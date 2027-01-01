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

    func testHoldingRowKeepsTwoLineLayoutAndMasksReturnColors() throws {
        let suite = "HoldingRow-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func render(balance: Double, hidden: Bool, size: DynamicTypeSize = .large,
                    name: String = "贵州茅台", alias: String? = nil) throws -> UIImage {
            let account = AssetAccount(name: name, category: .investment, subType: .stock,
                                       ticker: "600519", balance: balance, costBasis: 10_000)
            account.investmentAlias = alias
            let view = InvestmentHoldingRow(account: account, hidden: hidden, redUp: true)
                .frame(width: 280)
                .background(Color.appCard)
                .environment(\.colorScheme, .light)
                .dynamicTypeSize(size)
                .defaultAppStorage(defaults)
            return try XCTUnwrap(ImageRenderer(content: view).uiImage)
        }
        let normal = try render(balance: 11_000, hidden: false)
        let masked = try render(balance: 11_000, hidden: true)
        let loss = try render(balance: 9_000, hidden: true)
        let longAmount = try render(balance: 123_456_789.12, hidden: true)
        XCTAssertEqual(normal.size, CGSize(width: 280, height: 72))
        let fund = "易方达中证红利低波动ETF联接发起式A"
        XCTAssertEqual(try render(balance: 0, hidden: false, name: fund).size, normal.size)
        XCTAssertEqual(try render(balance: 9_028.92, hidden: false, name: fund).size, normal.size)
        XCTAssertEqual(try render(balance: 11_000, hidden: false, alias: fund).size, normal.size)
        XCTAssertEqual(normal.size, masked.size)
        XCTAssertNotEqual(normal.pngData(), masked.pngData())
        XCTAssertEqual(masked.pngData(), loss.pngData())
        XCTAssertEqual(masked.pngData(), longAmount.pngData())
        let large = try render(balance: 11_000, hidden: false, size: .accessibility2)
        XCTAssertGreaterThan(large.size.height, normal.size.height)
    }

    func testAmountMaskKeepsLayoutAndConcealsDigitCount() throws {
        let suite = "AmountMask-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func render(_ value: Double, style: AmountStyle, hidden: Bool, width: CGFloat?) throws -> UIImage {
            defaults.set(hidden, forKey: SettingsKey.amountsHidden)
            let view = AmountText(value: value, style: style)
                .frame(width: width, alignment: style == .hero ? .leading : .trailing)
                .padding(12)
                .background(Color.white)
                .environment(\.colorScheme, .light)
                .defaultAppStorage(defaults)
            return try XCTUnwrap(ImageRenderer(content: view).uiImage)
        }
        for style in [AmountStyle.hero, .row, .subtotal] {
            for amount in [2.0, 1234567.89] {
                let visible = try render(amount, style: style, hidden: false, width: nil)
                let hidden = try render(amount, style: style, hidden: true, width: nil)
                XCTAssertEqual(visible.size, hidden.size)
                XCTAssertNotEqual(visible.pngData(), hidden.pngData())
            }
            let short = try render(2, style: style, hidden: true, width: 320)
            let long = try render(1234567.89, style: style, hidden: true, width: 320)
            XCTAssertEqual(short.pngData(), long.pngData())
        }
    }

    func testPrivateAllocationBarConcealsSegmentsAndProportions() throws {
        let suite = "AllocationBar-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        func render(_ segments: [CategoryShare], hidden: Bool) throws -> Data {
            defaults.set(hidden, forKey: SettingsKey.amountsHidden)
            let view = AllocationBar(segments: segments)
                .frame(width: 320)
                .background(Color.white)
                .environment(\.colorScheme, .light)
                .defaultAppStorage(defaults)
            let image = try XCTUnwrap(ImageRenderer(content: view).uiImage)
            XCTAssertEqual(image.size, CGSize(width: 320, height: 18))
            return try XCTUnwrap(image.pngData())
        }

        let split = [CategoryShare(category: .investment, total: 75, share: 0.75),
                     CategoryShare(category: .liquid, total: 25, share: 0.25)]
        let single = [CategoryShare(category: .liquid, total: 100, share: 1)]
        let mask = try render(split, hidden: true)
        XCTAssertNotEqual(mask, try render(split, hidden: false))
        XCTAssertEqual(mask, try render(single, hidden: true))
        XCTAssertEqual(mask, try render([], hidden: true))
    }

    func testGraphiteScreens() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let container = PreviewSeeder.previewContainer()
        let suite = "GraphiteScreens-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let variants: [(ColorScheme, AppFontSize, String)] = [
            (.light, .standard, "light"), (.dark, .standard, "dark"),
            (.light, .extraLarge, "extra-large"), (.light, .standard, "private")
        ]
        for (scheme, fontSize, mode) in variants {
            defaults.set(mode == "private", forKey: SettingsKey.amountsHidden)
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
                if screen == .balance || screen == .home || screen == .allocation {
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
                if screen == .home || screen == .allocation {
                    let sheet = try XCTUnwrap(window.rootViewController?.presentedViewController)
                    XCTAssertNotNil(sheet.viewIfLoaded?.window)
                    if window.traitCollection.horizontalSizeClass == .compact,
                       window.traitCollection.verticalSizeClass == .regular {
                        let large = sheet.view.bounds.height > window.bounds.height / 2
                        XCTAssertEqual(large, screen == .allocation)
                    }
                }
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
                HomeOverviewView(showAllocation: screen == .allocation, allocationEnabled: screen != .balance)
            case .investment:
                InvestmentView()
            case .trend:
                AllocationPages(shares: [], open: { _ in }, page: .history, select: { _ in })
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
