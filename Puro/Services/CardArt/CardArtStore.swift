import Foundation
import CoreGraphics
import CoreML
import OSLog

struct CardFeatureModel {
    private let model: MLModel

    init(bundle: Bundle = .main, units: MLComputeUnits = .all) throws {
        guard let url = bundle.url(forResource: "CardEncoder", withExtension: "mlmodelc")
        else { throw CardArtFailure.model }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        model = try MLModel(contentsOf: url, configuration: configuration)
        let metadata = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String]
        guard metadata?["encoder"] == CardIndex.checkpoint,
              metadata?["preprocess"] == CardIndex.preprocessing else { throw CardArtFailure.incompatible }
    }

    func probeSimilarity() throws -> Float {
        let input = (0..<(CardPixels.edge * CardPixels.edge * 3)).map { UInt8(truncatingIfNeeded: $0) }
        guard let cosine = CardModelProbe.similarity(try encode(input)) else { throw CardArtFailure.model }
        return cosine
    }

    // Select a verified execution path once at load time, before accepting camera frames.
    static func verified() throws -> Self {
        let log = Logger(subsystem: "com.hanwei.puro", category: "CardEncoder")
        for units in [MLComputeUnits.all, .cpuOnly] {
            try Task.checkCancellation()
            guard let candidate = try? Self(units: units),
                  let cosine = try? candidate.probeSimilarity() else {
                log.error("Encoder probe failed for compute units \(units.rawValue)")
                continue
            }
            log.info("Encoder probe units \(units.rawValue), cosine \(cosine)")
            if cosine >= CardModelProbe.minimumCosine { return candidate }
        }
        throw CardArtFailure.model
    }

    func encode(_ pixels: [UInt8]) throws -> [Float] {
        let edge = CardPixels.edge
        let side = NSNumber(value: edge)
        let input = try MLMultiArray(shape: [1, side, side, 3], dataType: .float32)
        guard pixels.count == input.count else { throw CardArtFailure.picture }
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, strides in
            for y in 0..<edge {
                for x in 0..<edge {
                    let start = y * strides[1] + x * strides[2]
                    for c in 0..<3 { buffer[start + c * strides[3]] = Float(pixels[(y * edge + x) * 3 + c]) }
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
    private var wifiOnly: Bool
    private var revision = UUID()
    private var model: CardFeatureModel?

    private init() {
        let defaults = UserDefaults.standard
        let wifiOnly = defaults.bool(forKey: "cardArtWiFiOnly")
        self.wifiOnly = wifiOnly
        guard let config = CardServiceConfiguration.bundled() else {
            service = nil
            return
        }
        let storage = CardServiceStorage(
            directory: URL.applicationSupportDirectory.appendingPathComponent("PuroCardCatalog", isDirectory: true),
            images: URL.cachesDirectory.appendingPathComponent("PuroCardImages", isDirectory: true),
            namespace: config.namespace
        )
        service = OnlineCardLibrary(configuration: config, storage: storage, wifiOnly: wifiOnly,
                                    bundledIndex: Bundle.main.url(forResource: "CardArtIndex", withExtension: "plist"))
    }

    private func library() throws -> OnlineCardLibrary {
        guard let service else { throw CardServiceError.unconfigured }
        return service
    }

    private func recognition() async throws -> CardIndex {
        let token = revision
        let index = try await library().recognitionIndex()
        guard revision == token else { throw CancellationError() }
        try Task.checkCancellation()
        if model == nil { model = try CardFeatureModel.verified() }
        return index
    }

    func prepare() async throws {
        _ = try await recognition()
    }

    func match(_ image: CGImage, kind: CardKind) async throws -> CardArtMatch {
        let index = try await recognition()
        guard let model else { throw CardArtFailure.model }
        var queries: [[Float]] = []
        for reversed in [false, true] {
            try Task.checkCancellation()
            let descriptor = try autoreleasepool {
                let pixels = try CardPixels.prepare(image, reversed: reversed)
                try Task.checkCancellation()
                return try model.encode(pixels)
            }
            queries.append(descriptor)
        }
        let match = try index.match(queries, kind: kind)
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

    func search(_ text: String, kind: CardKind, limit: Int = 40) async throws -> [CardArtChoice] {
        try await snapshot().catalog.search(text, kind: kind, limit: limit)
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
            catalog = await service?.cachedSnapshot()
        } else {
            catalog = try await snapshot()
        }
        guard let photo = catalog?.image(id, thumbnail: thumbnail) else { throw CardArtFailure.missingArt }
        return "\(id)/\(thumbnail ? 320 : 1024)/\(photo.sha256)"
    }

    func cachedImageData(for id: String, thumbnail: Bool) async -> Data? {
        await service?.cachedImage(id, thumbnail: thumbnail)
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
        let wifiOnly: Bool
        let count: Int
        let cacheBytes: Int64
    }

    func details() async -> Details {
        let status = await service?.status()
        return Details(configured: service != nil, wifiOnly: wifiOnly,
                       count: status?.count ?? 0, cacheBytes: status?.cacheBytes ?? 0)
    }

    private func changed() {
        revision = UUID()
        Task { @MainActor in NotificationCenter.default.post(name: .cardLibraryChanged, object: nil) }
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
