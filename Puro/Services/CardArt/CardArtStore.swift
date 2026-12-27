import Foundation
import CoreGraphics
import CoreML

struct CardFeatureModel {
    private let model: MLModel

    init(bundle: Bundle = .main) throws {
        guard let url = bundle.url(forResource: "CardEncoder", withExtension: "mlmodelc")
        else { throw CardArtFailure.model }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        model = try MLModel(contentsOf: url, configuration: configuration)
        let metadata = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String]
        guard metadata?["encoder"] == CardIndex.checkpoint,
              metadata?["preprocess"] == CardIndex.preprocessing else { throw CardArtFailure.incompatible }
    }

    func encode(_ pixels: [UInt8]) throws -> [Float] {
        let input = try MLMultiArray(shape: [1, 224, 224, 3], dataType: .float32)
        guard pixels.count == input.count else { throw CardArtFailure.picture }
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, strides in
            for y in 0..<224 {
                for x in 0..<224 {
                    let start = y * strides[1] + x * strides[2]
                    for c in 0..<3 { buffer[start + c * strides[3]] = Float(pixels[(y * 224 + x) * 3 + c]) }
                }
            }
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: ["pixels": MLFeatureValue(multiArray: input)])
        let output = try model.prediction(from: provider)
        guard let array = output.featureValue(for: "embedding")?.multiArrayValue,
              array.count == CardIndex.dimension else { throw CardArtFailure.model }
        let values = (0..<array.count).map { array[$0].floatValue }
        let norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
        guard norm.isFinite, norm > 0 else { throw CardArtFailure.model }
        return values.map { $0 / norm }
    }
}

actor CardArtStore {
    static let shared = CardArtStore()

    private let service: OnlineCardLibrary?
    private let preference: String?
    private var enabled: Bool
    private var wifiOnly: Bool
    private var revision = UUID()
    private var model: CardFeatureModel?
    private var online: OnlineCardLibrary? { enabled ? service : nil }

    private init() {
        let defaults = UserDefaults.standard
        let wifiOnly = defaults.bool(forKey: "cardArtWiFiOnly")
        self.wifiOnly = wifiOnly
        guard let config = CardServiceConfiguration.bundled() else {
            preference = nil
            enabled = false
            service = nil
            return
        }
        let namespace = config.namespace
        let key = "useOnlineCards." + namespace
        let storage = CardServiceStorage(
            directory: URL.applicationSupportDirectory.appendingPathComponent("PuroCardCatalog", isDirectory: true),
            images: URL.cachesDirectory.appendingPathComponent("PuroCardImages", isDirectory: true),
            namespace: namespace
        )
        // A restored backup can contain defaults, but never this device's excluded catalog.
        preference = key
        enabled = defaults.bool(forKey: key) && storage.readState().current != nil
        service = OnlineCardLibrary(configuration: config, storage: storage, wifiOnly: wifiOnly)
    }

    private func library() throws -> OnlineCardLibrary {
        guard let service else { throw CardServiceError.unconfigured }
        guard enabled else { throw CardServiceError.disabled }
        return service
    }

    private func recognition() async throws -> CardIndex {
        let token = revision
        let index = try await library().recognitionIndex()
        guard revision == token else { throw CancellationError() }
        try Task.checkCancellation()
        if model == nil {
            do { model = try CardFeatureModel() }
            catch { throw CardArtFailure.model }
        }
        return index
    }

    func recognitionDownloadBytes() async -> Int64 {
        await online?.status().downloadBytes ?? 0
    }

    func prepare() async throws {
        _ = try await recognition()
    }

    func match(_ image: CGImage) async throws -> CardArtMatch {
        let index = try await recognition()
        guard let model else { throw CardArtFailure.model }
        var queries: [CardDescriptor] = []
        for reversed in [false, true] {
            try Task.checkCancellation()
            let descriptor = try autoreleasepool {
                let pixels = try CardPixels.prepare(image, reversed: reversed)
                try Task.checkCancellation()
                return CardDescriptor(embedding: try model.encode(pixels), regions: CardPixels.regions(pixels))
            }
            queries.append(descriptor)
        }
        let match = try index.match(queries)
        try Task.checkCancellation()
        return match
    }

    private func snapshot() async throws -> OnlineCardCatalog {
        let token = revision
        let catalog = try await library().snapshot()
        guard token == revision else { throw CancellationError() }
        try Task.checkCancellation()
        return catalog
    }

    func search(_ text: String, limit: Int = 40) async throws -> [CardArtChoice] {
        try await snapshot().catalog.search(text, limit: limit)
    }

    func products(for artworkID: String) async throws -> [CardArtChoice] {
        guard UUID(uuidString: artworkID) != nil else { return [] }
        let catalog = try await snapshot().catalog
        guard let row = catalog.locations[artworkID] else { return [] }
        return catalog.groups[row].choices
    }

    func imageCacheKey(for id: String, thumbnail: Bool, cachedOnly: Bool) async throws -> String {
        guard UUID(uuidString: id) != nil else { throw CardArtFailure.missingArt }
        let catalog: OnlineCardCatalog?
        if cachedOnly {
            catalog = await online?.cachedSnapshot()
        } else {
            catalog = try await snapshot()
        }
        guard let photo = catalog?.image(id, thumbnail: thumbnail) else { throw CardArtFailure.missingArt }
        return "\(id)/\(thumbnail ? 320 : 1024)/\(photo.sha256)"
    }

    func cachedImageData(for id: String, thumbnail: Bool) async -> Data? {
        await online?.cachedImage(id, thumbnail: thumbnail)
    }

    /// In-memory eviction preferences only. Never prefetch or transmit this set.
    func prioritizeWalletImages(_ ids: Set<String>) async {
        await service?.prioritize(ids)
    }

    func imageData(for artworkID: String, thumbnail: Bool) async throws -> Data {
        guard UUID(uuidString: artworkID) != nil else { throw CardArtFailure.missingArt }
        return try await library().imageData(artworkID, thumbnail: thumbnail)
    }

    struct Details: Sendable {
        let configured: Bool
        let online: Bool
        let wifiOnly: Bool
        let onlineCount: Int
        let cacheBytes: Int64
        let indexBytes: Int64
        let releaseID: String?
        let expiresAt: Date?
    }

    func details() async -> Details {
        let status = await service?.status()
        return Details(configured: service != nil, online: enabled, wifiOnly: wifiOnly,
                       onlineCount: status?.count ?? 0, cacheBytes: status?.cacheBytes ?? 0,
                       indexBytes: status?.indexBytes ?? 0, releaseID: status?.releaseID, expiresAt: status?.expiresAt)
    }

    private func changed() {
        revision = UUID()
        Task { @MainActor in NotificationCenter.default.post(name: .cardLibraryChanged, object: nil) }
    }

    func setOnline(_ value: Bool) async throws {
        guard let service, let preference else { throw CardServiceError.unconfigured }
        if value {
            let token = revision
            try await service.refresh()
            try Task.checkCancellation()
            guard revision == token else { throw CancellationError() }
        }
        enabled = value
        UserDefaults.standard.set(value, forKey: preference)
        changed()
        if !value { await service.invalidate(wifiOnly: wifiOnly) }
    }

    func refresh() async throws {
        try await library().refresh()
    }

    func setWiFiOnly(_ value: Bool) async {
        wifiOnly = value
        UserDefaults.standard.set(value, forKey: "cardArtWiFiOnly")
        await service?.invalidate(wifiOnly: value)
        changed()
    }

    func clearCache() async throws {
        try await service?.clearImages()
        changed()
    }
}

extension Notification.Name {
    static let cardLibraryChanged = Notification.Name("Puro.cardLibraryChanged")
}
