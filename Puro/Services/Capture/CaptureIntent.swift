import AppIntents
import Foundation
import UniformTypeIdentifiers

struct CaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "识别记账截图"
    static let description = IntentDescription("仅在本机识别付款和持仓截图，保存草稿，待你打开 Puro 核对。")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "截图", supportedContentTypes: [.image])
    var screenshot: IntentFile

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard UserDefaults.standard.bool(forKey: CaptureInbox.enabledKey) else {
            throw CaptureError.disabled
        }
        do {
            let draft = try await CaptureReader.read(screenshot.data)
            try await CaptureInbox.shared.saveFromShortcut(draft)
            return .result(dialog: "已存入 Puro 待核对，尚未入账。")
        } catch let error as CaptureError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CaptureError.failed
        }
    }
}
