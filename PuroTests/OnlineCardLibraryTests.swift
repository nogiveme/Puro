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
    func object(_ name: String) -> Data? { objects[name] }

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

    func library(time: Date? = nil, transport: MockCardServer? = nil, bundledIndex: URL? = nil) -> OnlineCardLibrary {
        let instant = time ?? now
        return OnlineCardLibrary(configuration: config, storage: storage, wifiOnly: true,
                                 bundledIndex: bundledIndex, transport: transport ?? server, clock: { instant })
    }

    func makeBundle() async throws -> URL {
        let files = ["manifest": try await release(), "catalog": await server.object("catalog.json")!,
                     "vectors": await server.object("vectors.f16")!]
        let url = directory.appendingPathComponent("CardArtIndex.plist")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListEncoder().encode(files).write(to: url)
        return url
    }

    func release(issued: Int = 0, revoke: Bool = false, incompatible: Bool = false,
                 axis: Int? = 0) async throws -> Data {
        func file(_ name: String, _ data: Data) -> [String: Any] {
            ["name": name, "bytes": data.count, "sha256": CardDigest.of(data)]
        }
        let image: [String: Any] = ["width": 320, "height": 200, "bytes": Self.jpeg.count,
                                    "sha256": CardDigest.of(Self.jpeg)]
        let choice = CardArtChoice(artworkID: Self.artworkID, productID: UUID().uuidString,
                                   issuer: "测试银行", name: "联调", organization: "", tier: "",
                                   isCredit: false, isPortrait: false)
        let row: [String: Any] = ["artworkID": Self.artworkID,
            "choices": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(choice))],
            "thumb": image, "display": image]
        let catalog = try JSONSerialization.data(withJSONObject: [row])
        var vectors = Data(repeating: 0, count: CardIndex.dimension * 2)
        if let axis { vectors[axis * 2 + 1] = 0x3c } // Little-endian Float16(1).
        let recognition: [String: Any] = [
            "model": incompatible ? "other" : CardIndex.checkpoint, "preprocess": CardIndex.preprocessing,
            "dimension": CardIndex.dimension, "vectors": file("vectors.f16", vectors)]
        let start = Int(now.timeIntervalSince1970) + issued
        let fields: [String: Any] = [
            "format": 3, "releaseID": UUID().uuidString, "visibility": "approved",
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
        await server.serve(CardDigest.of(Self.jpeg) + ".jpg", Self.jpeg)
        return envelope
    }

    func cleanup() { try? FileManager.default.removeItem(at: directory) }
}

final class OnlineCardLibraryTests: XCTestCase {
    func testAppContainsServiceConfigurationWithoutPrivateAssets() async throws {
        let config = try XCTUnwrap(CardServiceConfiguration.bundled())
        XCTAssertEqual(config.base.scheme, "https")
        XCTAssertEqual(config.base.appendingPathComponent("manifest.json").path, "/v1/card-art/manifest.json")
        XCTAssertEqual(config.publicKey.count, 32)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "CardArtIndex", withExtension: "plist"))
        let seed = try BundledCardIndex(url: url, key: config.publicKey, now: .now)
        XCTAssertEqual(seed.resources.count, 2)
        let all = seed.catalog.catalog.groups.flatMap(\.choices)
        let debit = seed.catalog.catalog.search("", kind: .debit, limit: all.count)
        let credit = seed.catalog.catalog.search("", kind: .credit, limit: all.count)
        XCTAssertFalse(debit.isEmpty)
        XCTAssertFalse(credit.isEmpty)
        XCTAssertEqual(debit, all.filter { !$0.isCredit })
        XCTAssertEqual(credit, all.filter(\.isCredit))
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let library = OnlineCardLibrary(configuration: config, storage: fixture.storage, wifiOnly: true,
                                        bundledIndex: url, transport: fixture.server)
        let index = try await library.recognitionIndex()
        XCTAssertEqual(index.groups.count, seed.catalog.entries.count)
        XCTAssertEqual(index.groups.flatMap(\.choices), all)
        for name in ["r2.env", "signing.pem", "cards.sqlite3", "vectors.f16"] {
            XCTAssertNil(Bundle.main.url(forResource: name, withExtension: nil))
        }
    }

    func testFreshInstallHasLocalIndexEvenAfterOnlineExpiry() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let url = try await fixture.makeBundle()
        let offline = MockCardServer()
        let library = fixture.library(time: fixture.now.addingTimeInterval(30 * 86_400),
                                      transport: offline, bundledIndex: url)
        let catalog = await library.cachedSnapshot()
        XCTAssertEqual(catalog?.catalog.search("联调", kind: .debit, limit: 1).count, 1)
        let index = try await library.recognitionIndex()
        XCTAssertEqual(index.groups.count, 1)
        XCTAssertEqual(index.vectors.first, 1)
        let requests = await offline.requests
        XCTAssertTrue(requests.allSatisfy { $0.url.lastPathComponent == "manifest.json" })
        XCTAssertEqual(fixture.storage.indexBytes, 0)
        XCTAssertThrowsError(try BundledCardIndex(url: url, key: Data(repeating: 0, count: 32), now: fixture.now))
    }

    func testBundleDoesNotUndoRevocationAndIncompleteUpdateDoesNotDisplaceIt() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let url = try await fixture.makeBundle()
        let library = fixture.library(bundledIndex: url)
        let initial = await library.status()
        _ = try await fixture.release(issued: 1, axis: 1)
        await fixture.server.serve("vectors.f16", Data())
        do {
            try await library.refresh()
            XCTFail("Partial release was accepted")
        } catch CardServiceError.invalid {}
        let preserved = await library.status()
        XCTAssertEqual(preserved.releaseID, initial.releaseID)
        _ = try await fixture.release(issued: 2, revoke: true)
        do {
            try await library.refresh()
            XCTFail("Invalid replacement was accepted")
        } catch CardServiceError.invalid {}
        let restart = fixture.library(time: fixture.now.addingTimeInterval(86_400), bundledIndex: url)
        let revoked = await restart.cachedSnapshot()
        XCTAssertNil(revoked)
    }

    func testSignedZeroVectorDoesNotDisplaceWorkingIndex() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let url = try await fixture.makeBundle()
        let library = fixture.library(bundledIndex: url)
        let initial = await library.status()
        _ = try await fixture.release(issued: 1, axis: nil)
        do {
            try await library.refresh()
            XCTFail("Invalid embedding was accepted")
        } catch CardServiceError.invalid {}
        let preserved = await library.status()
        XCTAssertEqual(preserved.releaseID, initial.releaseID)
        let offline = fixture.library(transport: MockCardServer(), bundledIndex: url)
        let restored = try await offline.recognitionIndex()
        XCTAssertEqual(restored.vectors.first, 1)
    }

    func testRefreshReusesBundledFeaturesAndRestoresUpdatedIndexOffline() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        let url = try await fixture.makeBundle()
        let library = fixture.library(bundledIndex: url)
        try await library.refresh()
        let first = await fixture.server.requests
        XCTAssertEqual(first.map(\.url.lastPathComponent), ["manifest.json"])
        _ = try await fixture.release(issued: 1, axis: 1)
        try await library.refresh()
        let updates = await fixture.server.requests
        XCTAssertEqual(updates.dropFirst().map(\.url.lastPathComponent), ["manifest.json", "catalog.json", "vectors.f16"])
        let offline = MockCardServer()
        let restored = fixture.library(transport: offline, bundledIndex: url)
        let updated = try await restored.recognitionIndex()
        XCTAssertEqual(updated.vectors[1], 1)
        let expired = fixture.library(time: fixture.now.addingTimeInterval(7200), transport: offline, bundledIndex: url)
        let baseline = try await expired.recognitionIndex()
        XCTAssertEqual(baseline.vectors.first, 1)
    }

    func testLazyDownloadsCoalescingAndOfflineReuse() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        _ = try await fixture.release()
        let library = fixture.library()
        let snapshot = try await library.snapshot()
        let id = try XCTUnwrap(snapshot.catalog.search("联调", kind: .debit, limit: 40).first?.artworkID)
        let first = await fixture.server.requests
        XCTAssertEqual(first.map(\.url.lastPathComponent), ["manifest.json", "catalog.json"])
        XCTAssertEqual(first.first?.url.absoluteString, "https://cards.example.com/v1/card-art/manifest.json")

        async let one = library.imageData(id, thumbnail: true)
        async let two = library.imageData(id, thumbnail: true)
        let (a, b) = try await (one, two)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, TestCardRelease.jpeg)
        let index = try await library.recognitionIndex()
        XCTAssertEqual(index.vectors.count, 512)
        let requests = await fixture.server.requests
        XCTAssertEqual(requests.count, 4)
        XCTAssertTrue(requests.contains { $0.url.path.hasPrefix("/v1/card-art/images/") })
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

    func testIncompatibleModelCannotReplaceCatalog() async throws {
        let fixture = TestCardRelease()
        defer { fixture.cleanup() }
        _ = try await fixture.release()
        let library = fixture.library()
        let valid = try await library.snapshot()
        _ = try await fixture.release(issued: 1, incompatible: true)
        do {
            try await library.refresh()
            XCTFail("Unknown model was accepted")
        } catch CardArtFailure.incompatible {}
        let current = await library.cachedSnapshot()
        XCTAssertEqual(current?.manifest.releaseID, valid.manifest.releaseID)
        XCTAssertEqual(current?.catalog.search("银行", kind: .debit, limit: 40).count, 1)
        await fixture.server.useNotModified()
        try await library.refresh()
        let requests = await fixture.server.requests
        XCTAssertEqual(requests.count, 4)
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
