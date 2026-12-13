import Foundation
import SwiftUI
import Observation
import LocalAuthentication

enum PrivacyError: LocalizedError, Sendable {
    case biometricsUnavailable

    var errorDescription: String? {
        switch self {
        case .biometricsUnavailable: "此设备未启用 Face ID 或 Touch ID"
        }
    }
}

/// Face ID / Touch ID 解锁与后台隐私遮罩状态。
///
/// 如果没有 `NSFaceIDUsageDescription`（需要一次性在 Xcode 里添加），
/// 生物识别会自动关闭而不是崩溃，App 仍可正常使用。
@MainActor
@Observable
final class PrivacyManager {
    var isLocked = false
    var isAuthenticating = false
    var lastError: String?

    let biometricsAvailable: Bool

    private let defaults: UserDefaults
    private let authenticator: () async throws -> Bool

    init(
        defaults: UserDefaults = .standard,
        biometricsProbe: @escaping () -> Bool = PrivacyManager.deviceBiometricsAvailable,
        authenticator: @escaping () async throws -> Bool = PrivacyManager.performDeviceAuthentication
    ) {
        self.defaults = defaults
        self.biometricsAvailable = biometricsProbe()
        self.authenticator = authenticator
    }

    var isPrivacyEnabled: Bool {
        (defaults.object(forKey: SettingsKey.privacyLockEnabled) as? Bool) ?? true
    }

    /// 冷启动时先上锁，再尝试自动解锁。
    func prepareForLaunch() {
        guard isPrivacyEnabled, biometricsAvailable else {
            isLocked = false
            return
        }
        isLocked = true
        Task { await unlock() }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive, .background:
            if isPrivacyEnabled, biometricsAvailable {
                isLocked = true
            }
        case .active:
            if !isPrivacyEnabled {
                isLocked = false
            } else if isLocked {
                Task { await unlock() }
            }
        @unknown default:
            break
        }
    }

    func unlock() async {
        guard isLocked else { return }
        guard isPrivacyEnabled else {
            isLocked = false
            return
        }
        guard biometricsAvailable else {
            isLocked = false
            return
        }
        guard !isAuthenticating else { return }

        isAuthenticating = true
        defer { isAuthenticating = false }

        do {
            let success = try await authenticator()
            if success {
                isLocked = false
                lastError = nil
            } else {
                lastError = "验证未通过，请重试"
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Device probes

    nonisolated static func deviceBiometricsAvailable() -> Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "NSFaceIDUsageDescription") != nil else {
            return false
        }
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            error: &error
        )
    }

    nonisolated static func performDeviceAuthentication() async throws -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            error: &error
        ) else {
            throw PrivacyError.biometricsUnavailable
        }

        return try await withCheckedThrowingContinuation { continuation in
            context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "解锁 Puro 的资产数据"
            ) { success, authError in
                if let authError {
                    continuation.resume(throwing: authError)
                } else {
                    continuation.resume(returning: success)
                }
            }
        }
    }
}
