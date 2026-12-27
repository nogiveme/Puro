import AVFoundation
@preconcurrency import CoreGraphics
import Observation
import PhotosUI
import SwiftUI

enum CardScannerMode: Identifiable {
    case camera, catalog
    var id: Self { self }
}

enum CardScanIssue {
    case permission
    case unavailable
    case catalog(String)
    case photo(ScanGuidance)
    case wrongKind(CardKind)
    case unknown

    var title: String {
        switch self {
        case .permission: "未开启相机权限"
        case .unavailable: "相机暂时不可用"
        case .catalog: "无法开始识别"
        case .photo(.blur): "卡面不够清晰"
        case .photo(let problem): problem.rawValue
        case .wrongKind(let kind): "此处仅支持\(kind.rawValue)"
        case .unknown: "暂未找到匹配的卡面"
        }
    }

    var detail: String {
        switch self {
        case .permission: "可在系统设置中允许 Puro 使用相机，或手动查找卡面。"
        case .unavailable: "请检查相机是否正被占用，也可以从相册选择单张卡片。"
        case .catalog(let message): message
        case .photo: "请拍摄一张银行卡正面，露出四个角。"
        case .wrongKind: "请核对卡片类型，或返回对应的分类添加卡片。"
        case .unknown: "可以按银行或卡产品查找，也可以先记账，之后再补充卡面。"
        }
    }
}

@MainActor @Observable
final class CardScanModel {
    enum Screen {
        case preparing, camera, reading, album, catalog
        case realign(ScanGuidance)
        case review([CardCandidate])
        case message(CardScanIssue)
    }

    private(set) var screen = Screen.preparing
    private(set) var camera: CardCamera?
    private(set) var progress = CardCaptureProgress(guidance: .align)
    private(set) var hasTorch = false
    private(set) var torchOn = false
    let kind: CardKind
    var suggestion: CardSelection?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var retrying = false
    @ObservationIgnored private var albumOrigin: Screen?

    init(kind: CardKind) { self.kind = kind }

    func stop() {
        generation = UUID()
        work?.cancel()
        work = nil
        camera?.stop()
        camera = nil
        suggestion = nil
        hasTorch = false
        torchOn = false
        progress = CardCaptureProgress(guidance: .align)
        if case .album = screen { screen = .message(.photo(.invalid)) }
    }

    func resume(presentAlbum: @escaping @MainActor () -> Void) {
        switch screen {
        case .preparing: retry(presentAlbum: presentAlbum)
        case .camera, .reading, .realign: open()
        default: break
        }
    }

    func retry(presentAlbum: @escaping @MainActor () -> Void) {
        open(presentAlbum: albumOrigin == nil ? nil : presentAlbum)
    }

    /// Manual retries can bypass the automatic cooldown after a failed download.
    static func retryMissingCatalog() async throws {
        let store = CardArtStore.shared
        let details = await store.details()
        try Task.checkCancellation()
        if details.configured && details.count == 0 { try await store.refresh() }
    }

    func libraryChanged() {
        guard case .review = screen else { return }
        stop()
        screen = .message(.catalog(CardServiceError.outOfDate.localizedDescription))
    }

    func open(_ mode: CardScannerMode = .camera, retry: Bool = false,
              presentAlbum: (@MainActor () -> Void)? = nil) {
        let previous = screen
        // Keep the original screen through interruptions, without retaining a view callback.
        albumOrigin = presentAlbum == nil ? nil : (albumOrigin ?? previous)
        stop()
        guard mode == .camera else { screen = .catalog; return }
        retrying = retry
        screen = .preparing
        let token = generation
        work = Task { [weak self] in
            do {
                if case .message(.catalog) = previous { try await Self.retryMissingCatalog() }
                try await CardArtStore.shared.prepare()
                try Task.checkCancellation()
                if let presentAlbum {
                    guard let self, self.generation == token else { return }
                    self.work = nil
                    self.screen = self.albumOrigin ?? previous
                    self.albumOrigin = nil
                    presentAlbum()
                    return
                }
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self, self.generation == token else { return }
                work = nil
                guard granted else { screen = .message(.permission); return }
                camera = CardCamera { [weak self] event in
                    guard let self, self.generation == token else { return }
                    self.receive(event)
                }
                screen = .camera
            } catch {
                guard let self, self.generation == token else { return }
                work = nil
                screen = .message(.catalog(error.localizedDescription))
            }
        }
    }

    func toggleTorch() {
        guard hasTorch else { return }
        torchOn.toggle()
        camera?.setTorch(torchOn)
    }

    private func receive(_ event: CameraEvent) {
        switch event {
        case .opened(let available):
            hasTorch = available
            if !available { torchOn = false }
        case .progress(let current):
            if current != progress { progress = current }
        case .photo(let data):
            read { data }
        case .interrupted:
            stop()
            screen = .message(.unavailable)
        }
    }

    func useAlbum(_ item: PhotosPickerItem) {
        albumOrigin = screen
        read(fromAlbum: true) {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw ScanGuidance.invalid }
            return data
        }
    }

    // Keep raw bytes and pixels inside a single cancellable operation. The
    // observable UI receives only the result and public catalog identifiers.
    private func read(fromAlbum: Bool = false, data: @escaping @Sendable () async throws -> Data) {
        stop()
        screen = fromAlbum ? .album : .reading
        let token = generation
        let revision = WalletArtworkCache.shared.revision
        let kind = self.kind
        work = Task { [weak self] in
            do {
                let result = try await Self.match(data: data, fromAlbum: fromAlbum, kind: kind)
                guard let self, self.generation == token else { return }
                guard revision == WalletArtworkCache.shared.revision else { throw CardServiceError.outOfDate }
                work = nil
                let candidates = CardCandidate.grouped(result.choices)
                guard !candidates.isEmpty else { screen = .message(.unknown); return }
                screen = .review(Array(candidates.prefix(3)))
                if result.automatic, result.choices.count == 1, let product = result.choices.first {
                    suggestion = CardSelection(product)
                }
            } catch {
                guard let self, self.generation == token else { return }
                work = nil
                if case CardArtFailure.wrongKind(let expected) = error {
                    screen = .message(.wrongKind(expected))
                } else if error is CardArtFailure || error is CardServiceError {
                    screen = .message(.catalog(error.localizedDescription))
                } else if !fromAlbum, !retrying, let issue = error as? ScanGuidance {
                    // Re-arm once for a failed high-resolution quality check,
                    // never for an uncertain match or an unknown card.
                    screen = .realign(issue)
                    work = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(1600))
                        guard let self, self.generation == token else { return }
                        self.open(retry: true)
                    }
                } else {
                    screen = .message(.photo(error as? ScanGuidance ?? .invalid))
                }
            }
        }
    }

    private nonisolated static func match(
        data: @Sendable () async throws -> Data, fromAlbum: Bool, kind: CardKind
    ) async throws -> CardArtMatch {
        try Task.checkCancellation()
        let bytes = try await data()
        try Task.checkCancellation()
        let image = try autoreleasepool { try CardImaging.extract(bytes, fromAlbum: fromAlbum) }
        try Task.checkCancellation()
        return try await CardArtStore.shared.match(image, kind: kind)
    }

    func noneMatched() {
        stop()
        screen = .message(.unknown)
    }
}
