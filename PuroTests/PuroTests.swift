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

    @MainActor
    func testRootViewCanBeConstructed() {
        _ = ContentView().body
    }
}
