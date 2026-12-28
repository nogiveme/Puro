import ImageIO
@preconcurrency import CoreGraphics
import SwiftUI

/// Only the images from a validated catalog can enter this cache. There is
/// intentionally no API for caching a camera capture or an album selection.
@MainActor @Observable
final class WalletArtworkCache {
    static let shared = WalletArtworkCache()
    private(set) var revision = 0

    final class Art {
        let artworkID: String
        let revision: Int
        let image: CGImage

        init(artworkID: String, revision: Int, image: CGImage) {
            self.artworkID = artworkID
            self.revision = revision
            self.image = image
        }

        var aspect: CGFloat { CGFloat(image.width) / CGFloat(image.height) }
    }

    private let images = NSCache<NSString, Art>()
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        images.totalCostLimit = 28 * 1024 * 1024
        observer = NotificationCenter.default.addObserver(forName: .cardLibraryChanged, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.images.removeAllObjects()
                self?.revision += 1
            }
        }
    }

    func load(_ id: String, source: CardImageRequest.Source) async throws -> Art {
        let version = revision
        let thumbnail = source.isThumbnail
        let store = CardArtStore.shared
        // Even a memory hit must pass the current manifest and revocation checks.
        let token = try await store.imageCacheKey(for: id, thumbnail: thumbnail, cachedOnly: source.cachedOnly)
        let key = token as NSString
        try Task.checkCancellation()
        guard revision == version else { throw CancellationError() }
        if let cached = images.object(forKey: key) { return cached }
        let bytes: Data
        if source.cachedOnly {
            guard let data = await store.cachedImageData(for: id, thumbnail: thumbnail) else {
                throw CardArtFailure.missingArt
            }
            bytes = data
        } else {
            bytes = try await store.imageData(for: id, thumbnail: thumbnail)
        }
        try Task.checkCancellation()
        let image = try await Self.decode(bytes, limit: thumbnail ? 320 : 1024)
        try Task.checkCancellation()
        guard revision == version else { throw CancellationError() }
        let art = Art(artworkID: id, revision: version, image: image)
        images.setObject(art, forKey: key, cost: image.bytesPerRow * image.height)
        return art
    }

    private nonisolated static func decode(_ bytes: Data, limit: Int) async throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...1024).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...1024).contains(height)
        else { throw CardArtFailure.missingArt }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width <= limit, image.height <= limit else { throw CardArtFailure.missingArt }
        return image
    }
}

/// Each visible card owns its task. A size change can reuse a cached thumbnail
/// while loading the full image, without downloading both on a cold start.
struct CardImageLoader: ViewModifier {
    let artworkID: String?
    let thumbnail: Bool
    let tracksVisibility: Bool
    let update: @MainActor (WalletArtworkCache.Art?, Bool) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false

    func body(content: Content) -> some View {
        let active = scenePhase == .active && (!tracksVisibility || visible)
        let request = CardImageRequest(id: active ? artworkID : nil, thumbnail: thumbnail,
                                       revision: WalletArtworkCache.shared.revision)
        content
            .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
            .task(id: request, priority: thumbnail ? .utility : .userInitiated) {
                if thumbnail && request.id != nil {
                    // Let the expanded card start first and skip cells scrolled past quickly.
                    try? await Task.sleep(for: .milliseconds(100))
                }
                await request.resolve(load: WalletArtworkCache.shared.load, update: update)
            }
            .onDisappear { update(nil, false) }
    }
}

struct CatalogCardImage: View {
    let artworkID: String
    var thumbnail = false

    @State private var art: WalletArtworkCache.Art?
    @State private var unavailable = false

    var body: some View {
        ZStack {
            if let art, art.artworkID == artworkID, art.revision == WalletArtworkCache.shared.revision {
                Image(decorative: art.image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: thumbnail ? 5 : 12))
                    .frame(maxHeight: thumbnail ? 90 : 380)
            } else if unavailable {
                Label("此设备暂缺卡面", systemImage: "creditcard")
                    .appFont(thumbnail ? .caption : .subheadline).foregroundStyle(Color.appSecondaryText)
                    .frame(minHeight: 60)
            } else {
                ProgressView().frame(minHeight: 70)
            }
        }
        .modifier(CardImageLoader(artworkID: artworkID, thumbnail: thumbnail, tracksVisibility: thumbnail) {
            art = $0
            unavailable = $1
        })
    }
}

struct CardArtworkPreview: View {
    let artworkID: String?
    let institution: String

    var body: some View {
        Group {
            if let artworkID {
                CatalogCardImage(artworkID: artworkID).id(artworkID)
            } else if let template = WalletTemplateKind(institution: institution) {
                VirtualWalletCard(kind: template)
            }
        }
        .frame(maxWidth: 400)
        .shadow(color: .black.opacity(0.15), radius: 6, y: 5)
        .padding(.horizontal, 14)
    }
}
