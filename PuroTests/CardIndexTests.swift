import CryptoKit
import Foundation
import XCTest
@testable import Puro

final class CardIndexTests: XCTestCase {
    private let thresholds = CardThresholds(minimum: 0.65, automatic: 0.96, margin: 0.25, regionWeight: 0)
    private let region = [UInt8](repeating: 100, count: CardIndex.regionCount)

    func testMatchesPythonPreprocessingIncludingPortraitAndReverse() {
        let rgba = (0..<(28 * 45 * 4)).map { UInt8(truncatingIfNeeded: $0) }
        let pixels = rgba.withUnsafeBufferPointer {
            CardPixels.prepare(rgba: $0, width: 28, height: 45, reversed: true)
        }
        XCTAssertEqual(digest(Data(pixels)), "593528f38b8a073fdfa1876afaadf2d3893a0329e90b9ab7edb45588da281c83")
        XCTAssertEqual(digest(Data(CardPixels.regions(pixels))), "4b80ecef64caacf259028f060c0ce06975a6dced022de491f0320d258226246c")
    }

    func testCoreMLProbeMatchesPython() throws {
        let image = (0..<(224 * 224 * 3)).map { UInt8(truncatingIfNeeded: $0) }
        let observed = try CardFeatureModel().encode(image)
        let baseline = try XCTUnwrap(Data(base64Encoded: Self.probe, options: .ignoreUnknownCharacters))
        XCTAssertEqual(baseline.count, observed.count * 4)
        let cosine = baseline.withUnsafeBytes { bytes in
            observed.enumerated().reduce(Float(0)) { result, pair in
                let ref = bytes.loadUnaligned(fromByteOffset: pair.offset * 4, as: Float.self)
                return result + ref * pair.element
            }
        }
        XCTAssertGreaterThanOrEqual(cosine, 0.999)
    }

    func testDistinctCardsOrientationAndAmbiguity() throws {
        let first = group(), second = group(), shared = group(products: 2)
        let index = try CardIndex(groups: [first, second, shared], thresholds: thresholds,
                                  vectors: vector(0) + vector(1) + vector(2), regions: region + region + region)
        let miss = CardDescriptor(embedding: vector(8), regions: region)
        XCTAssertTrue(try index.match([miss]).choices.isEmpty)
        let match = try index.match([miss, CardDescriptor(embedding: vector(0), regions: region)])
        XCTAssertTrue(match.automatic)
        XCTAssertEqual(match.choices, first.choices)
        let ambiguous = try index.match([CardDescriptor(embedding: vector(2), regions: region)])
        XCTAssertEqual(ambiguous.choices.count, 2)
        XCTAssertFalse(ambiguous.automatic)
        let close = try index.match([CardDescriptor(embedding: vector(1), regions: region),
                                     CardDescriptor(embedding: vector(0), regions: region)])
        XCTAssertFalse(close.automatic)
        XCTAssertEqual(close.choices.count, 2)
        let wrongColors = CardDescriptor(embedding: vector(0), regions: [UInt8](repeating: 0, count: 160))
        XCTAssertFalse(try index.match([wrongColors]).automatic)
        XCTAssertEqual(index.search("银行 借记卡", limit: 2).count, 2)
        XCTAssertThrowsError(try index.match([CardDescriptor(embedding: [], regions: [])]))
        XCTAssertThrowsError(try CardIndex(groups: [first, first], thresholds: thresholds,
                                           vectors: vector(0) + vector(1), regions: region + region))
        XCTAssertThrowsError(try CardIndex(groups: [first], thresholds: thresholds,
                                           vectors: Array(repeating: Float.nan, count: 384), regions: region))
    }

    func testFailedImportDoesNotReplaceEitherVersion() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let library = CardPackLibrary(directory: base.appendingPathComponent("library"), bundled: nil)
        let file = base.appendingPathComponent("input.purocards")
        XCTAssertThrowsError(try library.load())
        try fixture().write(to: file)
        let first = try library.install(from: file)
        let bytes = try fixture()
        try bytes.write(to: file)
        let next = try library.install(from: file)
        XCTAssertNotEqual(first.url, next.url)
        XCTAssertTrue(library.canRevert)
        var corrupt = bytes
        corrupt[corrupt.endIndex - 1] = 0
        try corrupt.write(to: file)
        XCTAssertThrowsError(try library.install(from: file))
        try bytes.prefix(64).write(to: file)
        XCTAssertThrowsError(try library.install(from: file))
        try fixture(model: "wrong-encoder").write(to: file)
        XCTAssertThrowsError(try library.install(from: file))
        XCTAssertEqual(try library.load().url, next.url)
        XCTAssertEqual(try library.revert().url, first.url)
        XCTAssertFalse(library.canRevert)
        let id = first.index.groups[0].artworkID
        XCTAssertEqual(try first.imageData(for: id), Data([255, 216, 255, 217]))
        XCTAssertThrowsError(try first.imageData(for: UUID().uuidString))
    }

    private func vector(_ axis: Int) -> [Float] {
        (0..<384).map { $0 == axis ? 1 : 0 }
    }

    private func group(products: Int = 1) -> CardArtGroup {
        let id = UUID().uuidString
        let choices = (0..<products).map {
            CardArtChoice(artworkID: id, productID: UUID().uuidString, issuer: "银行", name: "样卡\($0)",
                          organization: "UnionPay", tier: "", isCredit: false, isPortrait: false)
        }
        return CardArtGroup(artworkID: id, choices: choices, review: false, offset: 0, length: 4,
                            imageHash: digest(Data([255, 216, 255, 217])))
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func fixture(model: String = CardIndex.checkpoint) throws -> Data {
        let sample = group()
        let choices = try JSONSerialization.jsonObject(with: JSONEncoder().encode(sample.choices))
        let info: [String: Any] = ["artworkID": sample.artworkID, "choices": choices, "review": false,
                                   "offset": 0, "length": 4, "imageHash": sample.imageHash]
        var vector = Data(count: 768)
        vector[1] = 0x3c
        let parts = [try JSONSerialization.data(withJSONObject: [info]), vector, Data(region), Data([255, 216, 255, 217])]
        let names = ["catalog.json", "vectors.f16", "regions.u8", "art.dat"]
        let files: [[String: Any]] = parts.enumerated().map { i, bytes in
            ["name": names[i], "length": bytes.count, "sha256": digest(bytes)]
        }
        let manifest: [String: Any] = [
            "model": model, "preprocess": CardIndex.preprocessing, "format": 1, "count": 1, "dimension": 384,
            "snapshot": sample.imageHash, "scope": "all", "visibility": "local", "files": files,
            "imageSet": sample.imageHash, "mapping": sample.imageHash, "thresholdVersion": "1234567890ab",
            "thresholds": ["minimum": 0.65, "automatic": 0.96, "margin": 0.25, "regionWeight": 0.0]
        ]
        let header = try JSONSerialization.data(withJSONObject: manifest)
        var payload = Data("PUROART1".utf8)
        withUnsafeBytes(of: UInt32(header.count).littleEndian) { payload.append(contentsOf: $0) }
        payload.append(header)
        parts.forEach { payload.append($0) }
        return payload
    }

    // Float32 little-endian output of encoder.CardEncoder on arange(...) % 256.
    private static let probe = """
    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
    """
}
