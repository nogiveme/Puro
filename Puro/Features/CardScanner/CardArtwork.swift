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
        let image: CGImage
        let products: [CardArtChoice]

        init(image: CGImage, products: [CardArtChoice]) {
            self.image = image
            self.products = products
        }

        var aspect: CGFloat { CGFloat(image.width) / CGFloat(image.height) }
    }

    private let images = NSCache<NSString, Art>()
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        images.totalCostLimit = 28 * 1024 * 1024
        observer = NotificationCenter.default.addObserver(forName: .cardPackChanged, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.images.removeAllObjects()
                self?.revision += 1
            }
        }
    }

    func load(_ id: String, thumbnail: Bool = false) async throws -> Art {
        let key = (id + (thumbnail ? "/small" : "/full")) as NSString
        if let cached = images.object(forKey: key) { return cached }
        let version = revision
        let products = try await CardArtStore.shared.products(for: id)
        guard !products.isEmpty else { throw CardArtFailure.missingArt }
        let bytes = try await CardArtStore.shared.imageData(for: id)
        try Task.checkCancellation()
        let image = try await Self.decode(bytes, limit: thumbnail ? 320 : 1024)
        try Task.checkCancellation()
        guard revision == version else { throw CancellationError() }
        let art = Art(image: image, products: products)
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

struct CatalogCardImage: View {
    let artworkID: String
    var thumbnail = false

    @State private var art: WalletArtworkCache.Art?
    @State private var unavailable = false

    var body: some View {
        Group {
            if let art {
                Image(decorative: art.image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: thumbnail ? 5 : 12))
                    .frame(maxHeight: thumbnail ? 90 : 380)
            } else if unavailable {
                Label("此设备暂缺卡面", systemImage: "creditcard")
                    .appFont(thumbnail ? 11 : 14).foregroundStyle(Color.appSecondaryText)
                    .frame(minHeight: 60)
            } else {
                ProgressView().frame(minHeight: 70)
            }
        }
        .task(id: artworkID + "/\(WalletArtworkCache.shared.revision)") {
            art = nil
            unavailable = false
            do { art = try await WalletArtworkCache.shared.load(artworkID, thumbnail: thumbnail) }
            catch { if !Task.isCancelled { unavailable = true } }
        }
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
