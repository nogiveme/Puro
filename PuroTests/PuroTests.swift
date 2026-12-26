import XCTest
import SwiftUI
@testable import Puro

final class PuroTests: XCTestCase {
    func testAppIdentity() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.hanwei.puro")
    }

    func testMinimumSupportedOS() {
        XCTAssertEqual(Bundle.main.infoDictionary?["MinimumOSVersion"] as? String, "18.0")
    }

    func testFontSizeFollowsSystemOrUsesOrderedPresets() {
        XCTAssertEqual(AppFontSize.system.resolved(system: .accessibility3), .accessibility3)
        XCTAssertEqual(AppFontSize.standard.resolved(system: .small), .large)
        let presets = AppFontSize.allCases.filter { $0 != .system }.map { $0.resolved(system: .large) }
        XCTAssertEqual(presets, [.small, .large, .xLarge, .xxxLarge])
    }

    @MainActor
    func testRootViewCanBeConstructed() {
        _ = ContentView().body
    }
}
