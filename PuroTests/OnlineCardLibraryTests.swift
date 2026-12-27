import CryptoKit
import Foundation
import XCTest
@testable import Puro

private actor MockCardServer: CardTransport {
    var requests = [CardRequest]()
    private var objects = [String: Data]()
    private var unchanged = false

    func serve(_ name: String, _ data: Data) { objects[name] = data }
    func useNotModified() { unchanged = true }

    func fetch(_ request: CardRequest) async throws -> CardResponse {
        requests.append(request)
        let name = request.url.lastPathComponent
        if unchanged && name == "manifest.json" {
            return CardResponse(status: 304, data: Data())
        }
        guard let bytes = objects[name] else { throw URLError(.notConnectedToInternet) }
        if name.hasSuffix(".jpg") { try await Task.sleep(for: .milliseconds(40)) }
        return CardResponse(status: 200, data: bytes, etag: "\"v1\"")
    }
}

private struct TestCardRelease {
    // One solid 320 x 200 thumbnail from the publisher's synthetic demo.
    static let jpeg = Data(base64Encoded:
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAYEBAUEBAYFBQUGBgYHCQ4JCQgICRINDQoOFRIWFhUSFBQXGiEcFxgfGRQUHScdHyIjJSUlFhwpLCgkKyEkJST/2wBDAQYGBgkICREJCREkGBQYJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCT/wAARCADIAUADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFgEBAQEAAAAAAAAAAAAAAAAAAAUG/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AjAGrQgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH/9k=")!
    static let artworkID = "00000000-0000-0000-0000-000000000001"
    let privateKey = Curve25519.Signing.PrivateKey()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let server = MockCardServer()

    var storage: CardServiceStorage {
        CardServiceStorage(directory: directory.appendingPathComponent("index"),
                           images: directory.appendingPathComponent("cache"))
    }

    var config: CardServiceConfiguration {
        CardServiceConfiguration(origin: "https://cards.example.com",
            publicKey: privateKey.publicKey.rawRepresentation.base64EncodedString())!
    }

    func library(time: Date? = nil, transport: MockCardServer? = nil) -> OnlineCardLibrary {
        let instant = time ?? now
        return OnlineCardLibrary(configuration: config, storage: storage, wifiOnly: true,
                                 transport: transport ?? server, clock: { instant })
    }

    func release(issued: Int = 0, revoke: Bool = false, incompatible: Bool = false) async throws -> Data {
        func file(_ name: String, _ data: Data) -> [String: Any] {
            ["name": name, "bytes": data.count, "sha256": CardDigest.of(data)]
        }
        let image: [String: Any] = ["width": 320, "height": 200, "bytes": Self.jpeg.count,
                                    "sha256": CardDigest.of(Self.jpeg)]
        let choice = CardArtChoice(artworkID: Self.artworkID, productID: UUID().uuidString,
                                   issuer: "测试银行", name: "联调", organization: "", tier: "",
                                   isCredit: false, isPortrait: false)
        let row: [String: Any] = ["artworkID": Self.artworkID, "review": false,
            "choices": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(choice))],
            "thumb": image, "display": image]
        let catalog = try JSONSerialization.data(withJSONObject: [row])
        var vectors = Data(repeating: 0, count: CardIndex.dimension * 2)
        vectors[1] = 0x3c // Little-endian Float16(1).
        let regions = Data(repeating: 80, count: CardIndex.regionCount)
        let recognition: [String: Any] = [
            "model": incompatible ? "other" : CardIndex.checkpoint, "preprocess": CardIndex.preprocessing,
            "dimension": CardIndex.dimension, "thresholdVersion": "0123456789ab",
            "thresholds": ["minimum": 0.65, "automatic": 0.96, "margin": 0.25, "regionWeight": 0],
            "vectors": file("vectors.f16", vectors), "regions": file("regions.u8", regions)]
        let start = Int(now.timeIntervalSince1970) + issued
        let fields: [String: Any] = [
            "format": 2, "releaseID": UUID().uuidString, "visibility": "approved",
            "issuedAt": start, "expiresAt": start + 3600, "count": 1,
            "catalog": file("catalog.json", catalog), "recognition": recognition,
            "revokedArtworkIDs": revoke ? [Self.artworkID] : [], "revokedHashes": [String]()]
        let payload = try JSONSerialization.data(withJSONObject: fields)
        let signature = try privateKey.signature(for: payload)
        let envelope = try JSONSerialization.data(withJSONObject: [
            "payload": payload.base64EncodedString(), "signature": signature.base64EncodedString()])
        await server.serve("manifest.json", envelope)
        await server.serve("catalog.json", revoke ? Data() : catalog)
        await server.serve("vectors.f16", vectors)
        await server.serve("regions.u8", regions)
        await server.serve(CardDigest.of(Self.jpeg) + ".jpg", Self.jpeg)
        return envelope
    }

    func cleanup() { try? FileManager.default.removeItem(at: directory) }
}

final class OnlineCardLibraryTests: XCTestCase {
    func testAppContainsServiceConfigurationWithoutPrivateAssets() throws {
        let config = try XCTUnwrap(CardServiceConfiguration.bundled())
        XCTAssertEqual(config.base.scheme, "https")
        XCTAssertEqual(config.base.appendingPathComponent("manifest.json").path, "/v1/card-art/manifest.json")
        XCTAssertEqual(config.publicKey.count, 32)
        for name in ["r2.env", "signing.pem", "cards.sqlite3", "vectors.f16", "regions.u8"] {
            XCTAssertNil(Bundle.main.url(forResource: name, withExtension: nil))
        }
    }

    func testLazyDownloadsCoalescingAndOfflineReuse() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        _ = try await fixture.release()
        let library = fixture.library()
        let snapshot = try await library.snapshot()
        let id = try XCTUnwrap(snapshot.catalog.search("联调", limit: 40).first?.artworkID)
        let first = await fixture.server.requests
        XCTAssertEqual(first.map(\.url.lastPathComponent), ["manifest.json", "catalog.json"])
        XCTAssertEqual(first.first?.url.absoluteString, "https://cards.example.com/v1/card-art/manifest.json")

        async let one = library.imageData(id, thumbnail: true)
        async let two = library.imageData(id, thumbnail: true)
        let (a, b) = try await (one, two)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, TestCardRelease.jpeg)
        let index = try await library.recognitionIndex()
        XCTAssertFalse(index.allowAutomatic)
        let requests = await fixture.server.requests
        XCTAssertEqual(requests.count, 5)
        XCTAssertTrue(requests.allSatisfy { $0.wifiOnly && $0.url.query == nil })
        XCTAssertEqual(requests.filter { $0.url.pathExtension == "jpg" }.count, 1)

        let offline = MockCardServer()
        let restored = fixture.library(transport: offline)
        let data = try await restored.imageData(id, thumbnail: true)
        XCTAssertEqual(data, a)
        _ = try await restored.recognitionIndex()
        let attempts = await offline.requests
        XCTAssertTrue(attempts.isEmpty)
        try await restored.clearImages()
        XCTAssertEqual(fixture.storage.cacheBytes, 0)
        XCTAssertGreaterThan(fixture.storage.indexBytes, 0)
    }

    func testIncompatibleModelStillAllowsSearchAndConditionalRefresh() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        _ = try await fixture.release(incompatible: true)
        let library = fixture.library()
        let snapshot = try await library.snapshot()
        XCTAssertEqual(snapshot.catalog.search("银行", limit: 40).count, 1)
        do {
            _ = try await library.recognitionIndex()
            XCTFail("Unknown model was accepted")
        } catch CardArtFailure.incompatible {}
        await fixture.server.useNotModified()
        try await library.refresh()
        let requests = await fixture.server.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests.last?.etag, "\"v1\"")
    }

    func testWrongKeyCorruptResourceAndExpiryFailClosed() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let signed = try await fixture.release()
        let key = fixture.config.publicKey
        XCTAssertThrowsError(try CardServiceManifest.verify(signed, key: Data(repeating: 0, count: 32),
                                                           now: fixture.now))
        XCTAssertThrowsError(try CardServiceManifest.verify(signed, key: key,
                                                           now: fixture.now.addingTimeInterval(3600)))
        let library = fixture.library()
        let id = TestCardRelease.artworkID
        let name = CardDigest.of(TestCardRelease.jpeg) + ".jpg"
        await fixture.server.serve(name, Data([0xff, 0xd8, 0xff, 0xd9]))
        do {
            _ = try await library.imageData(id, thumbnail: true)
            XCTFail("Bad image was accepted")
        } catch CardServiceError.invalid {}
        XCTAssertEqual(fixture.storage.cacheBytes, 0)
        await fixture.server.serve(name, TestCardRelease.jpeg)
        _ = try await library.imageData(id, thumbnail: true)
        let expired = fixture.library(time: fixture.now.addingTimeInterval(3600))
        let cached = await expired.cachedImage(id, thumbnail: true)
        XCTAssertNil(cached)
        XCTAssertEqual(fixture.storage.cacheBytes, 0)
    }

    func testRevocationSurvivesBrokenReplacementAndRestart() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let old = try await fixture.release()
        let library = fixture.library()
        _ = try await library.imageData(TestCardRelease.artworkID, thumbnail: true)
        _ = try await fixture.release(issued: 1, revoke: true)
        do {
            try await library.refresh()
            XCTFail("Corrupt replacement catalog was accepted")
        } catch CardServiceError.invalid {}
        XCTAssertEqual(fixture.storage.cacheBytes, 0)
        let restored = fixture.library()
        let status = await restored.status()
        XCTAssertEqual(status.count, 0)
        await fixture.server.serve("manifest.json", old)
        do {
            try await restored.refresh()
            XCTFail("Replayed manifest was accepted")
        } catch CardServiceError.outOfDate {}
    }

    func testFirstActivationPrunesOnlyManagedFilesAndOnlyAfterVerification() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let directory = fixture.storage.directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let orphan = directory.appendingPathComponent("unreferenced")
        let original = fixture.directory.appendingPathComponent("original")
        try Data([1]).write(to: orphan)
        try Data([1]).write(to: original)
        let library = fixture.library()
        await fixture.server.serve("manifest.json", Data())
        do {
            try await library.refresh()
            XCTFail("Invalid manifest accepted")
        } catch CardServiceError.invalid {}
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphan.path))
        _ = try await fixture.release()
        try await library.refresh()
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertNotNil(fixture.storage.readState().current)
    }

    func testDamagedNewCatalogPreservesValidSnapshotAndBlocksRollback() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let first = try await fixture.release()
        let library = fixture.library()
        let old = try await library.snapshot()
        _ = try await fixture.release(issued: 1)
        await fixture.server.serve("catalog.json", Data([0]))
        do {
            try await library.refresh()
            XCTFail("Damaged catalog accepted")
        } catch CardServiceError.invalid {}
        let restored = fixture.library()
        let status = await restored.status()
        XCTAssertEqual(status.releaseID, old.manifest.releaseID)
        await fixture.server.serve("manifest.json", first)
        do {
            try await restored.refresh()
            XCTFail("Old signed manifest accepted after a newer publication")
        } catch CardServiceError.outOfDate {}
    }

    func testUnavailableManifestIsThrottledButExplicitRetryWorks() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let library = fixture.library()
        for _ in 0..<5 {
            let result = try? await library.snapshot()
            XCTAssertNil(result)
        }
        let requests = await fixture.server.requests
        XCTAssertEqual(requests.count, 1)
        _ = try await fixture.release()
        try await library.refresh()
        let status = await library.status()
        XCTAssertEqual(status.count, 1)
    }

    func testCacheEvictsThumbnailsThenUnboundDisplaysWithinBudget() throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        var storage = fixture.storage
        storage.imageLimit = 10
        let data = (0...3).map { Data([0xff, 0xd8, UInt8($0), 0xff, 0xd9]) }
        let images = data.map { CardRendition(bytes: $0.count, width: 1, height: 1, sha256: CardDigest.of($0)) }
        for i in data.indices {
            try storage.cache(data[i], as: images[i], thumbnails: [images[2].sha256], preferred: [images[0].sha256])
            XCTAssertLessThanOrEqual(storage.cacheBytes, 10)
            if i == 2 {
                XCTAssertNil(storage.image(images[2]))
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)],
                    ofItemAtPath: storage.images.appendingPathComponent(images[1].sha256).path)
            }
        }
        XCTAssertEqual(storage.image(images[0]), data[0])
        XCTAssertNil(storage.image(images[1]))
        XCTAssertEqual(storage.image(images[3]), data[3])
    }
}
