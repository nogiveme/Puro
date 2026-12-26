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
    private let library = CardPackLibrary(
        directory: URL.applicationSupportDirectory.appendingPathComponent("PuroCardCatalog", isDirectory: true),
        bundled: Bundle.main.url(forResource: "ApprovedCatalog", withExtension: "purocards")
    )
    private var active: CardPack?
    private var model: CardFeatureModel?

    private func pack() throws -> CardPack {
        try Task.checkCancellation()
        if let active { return active }
        do {
            let catalog = try library.load()
            active = catalog
            return catalog
        } catch let failure as CardArtFailure {
            throw failure
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CardArtFailure.invalidPack
        }
    }

    func prepare() throws {
        _ = try pack()
        if model == nil {
            do { model = try CardFeatureModel() }
            catch { throw CardArtFailure.model }
        }
        try Task.checkCancellation()
    }

    func match(_ image: CGImage) throws -> CardArtMatch {
        try prepare()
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
        let match = try pack().index.match(queries)
        try Task.checkCancellation()
        return match
    }

    func search(_ text: String, limit: Int = 40) throws -> [CardArtChoice] {
        try pack().index.search(text, limit: limit)
    }

    func products(for artworkID: String) throws -> [CardArtChoice] {
        let index = try pack().index
        guard let row = index.locations[artworkID] else { return [] }
        return index.groups[row].choices
    }

    func imageData(for artworkID: String) throws -> Data {
        try pack().imageData(for: artworkID)
    }

    struct Details: Sendable {
        let count: Int
        let canRevert: Bool
    }

    func details() -> Details? {
        guard let current = try? pack() else { return nil }
        return Details(count: current.manifest.count, canRevert: library.canRevert)
    }

    func install(from url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        active = try library.install(from: url)
    }

    func revert() throws {
        active = try library.revert()
    }
}

extension Notification.Name {
    static let cardPackChanged = Notification.Name("Puro.cardPackChanged")
}
