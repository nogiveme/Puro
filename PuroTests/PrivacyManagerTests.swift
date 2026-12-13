import XCTest
import SwiftUI
import Foundation
@testable import Puro

/// Phase 5：隐私锁状态机（注入假的生物识别结果，不触碰真实 Face ID）。
@MainActor
final class PrivacyManagerTests: XCTestCase {

    private func makeDefaults(privacyEnabled: Bool) -> UserDefaults {
        let suite = "PrivacyManagerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set(privacyEnabled, forKey: SettingsKey.privacyLockEnabled)
        return defaults
    }

    private func makeManager(
        privacyEnabled: Bool,
        biometricsAvailable: Bool = true,
        authenticator: @escaping () async throws -> Bool = { true }
    ) -> PrivacyManager {
        PrivacyManager(
            defaults: makeDefaults(privacyEnabled: privacyEnabled),
            biometricsProbe: { biometricsAvailable },
            authenticator: authenticator
        )
    }

    func testLocksOnBackgroundWhenEnabled() {
        let manager = makeManager(privacyEnabled: true)
        XCTAssertTrue(manager.isPrivacyEnabled)
        XCTAssertTrue(manager.biometricsAvailable)

        manager.handleScenePhase(.background)

        XCTAssertTrue(manager.isLocked)
    }

    func testDoesNotLockWhenDisabled() {
        let manager = makeManager(privacyEnabled: false)
        XCTAssertFalse(manager.isPrivacyEnabled)

        manager.handleScenePhase(.background)

        XCTAssertFalse(manager.isLocked)
    }

    func testDoesNotLockWhenBiometricsUnavailable() {
        let manager = makeManager(privacyEnabled: true, biometricsAvailable: false)
        XCTAssertFalse(manager.biometricsAvailable)

        manager.handleScenePhase(.background)
        XCTAssertFalse(manager.isLocked)

        manager.prepareForLaunch()
        XCTAssertFalse(manager.isLocked)
    }

    func testUnlockSucceeds() async {
        let manager = makeManager(privacyEnabled: true)
        manager.handleScenePhase(.background)
        XCTAssertTrue(manager.isLocked)

        await manager.unlock()

        XCTAssertFalse(manager.isLocked)
        XCTAssertNil(manager.lastError)
    }

    func testFailedAuthenticationKeepsLock() async {
        let manager = makeManager(privacyEnabled: true, authenticator: { false })
        manager.handleScenePhase(.background)

        await manager.unlock()

        XCTAssertTrue(manager.isLocked)
        XCTAssertNotNil(manager.lastError)
    }

    func testThrownAuthenticationKeepsLock() async {
        let manager = makeManager(
            privacyEnabled: true,
            authenticator: { throw PrivacyError.biometricsUnavailable }
        )
        manager.handleScenePhase(.background)

        await manager.unlock()

        XCTAssertTrue(manager.isLocked)
        XCTAssertNotNil(manager.lastError)
    }

    func testActivePhaseClearsLockWhenPrivacyDisabled() {
        let manager = makeManager(privacyEnabled: false)
        manager.handleScenePhase(.inactive)
        XCTAssertFalse(manager.isLocked)

        manager.handleScenePhase(.active)
        XCTAssertFalse(manager.isLocked)
    }
}
