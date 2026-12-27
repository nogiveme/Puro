import Foundation
import CryptoKit

enum CardServiceError: LocalizedError, Equatable {
    case unconfigured, invalid, expired, unavailable, retired, disconnected, outOfDate

    var errorDescription: String? {
        switch self {
        case .unconfigured: "此版本尚未配置在线卡面服务，可以先记账。"
        case .invalid: "卡面资源未通过校验，请稍后重试。"
        case .expired: "在线卡库已过期，请联网更新。"
        case .unavailable: "暂未取得卡面，请稍后重试或先记账。"
        case .retired: "此卡面已暂停提供。"
        case .disconnected: "暂时无法连接卡面服务，请检查网络和 Wi-Fi 设置。"
        case .outOfDate: "在线卡库已更新，请重新选择。"
        }
    }
}

struct CardServiceConfiguration: Sendable {
    let base: URL
    let publicKey: Data

    init?(origin: String, publicKey: String) {
        guard let url = URL(string: origin), url.scheme == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/",
              let data = Data(base64Encoded: publicKey), data.count == 32 else { return nil }
        self.base = url.appendingPathComponent("v1/card-art", isDirectory: true)
        self.publicKey = data
    }

    static func bundled() -> Self? {
        guard let url = Bundle.main.url(forResource: "CardArtService", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode([String: String].self, from: data),
              let origin = config["origin"], let key = config["publicKey"] else { return nil }
        return Self(origin: origin, publicKey: key)
    }

    var namespace: String { CardDigest.of(Data(base.absoluteString.utf8) + publicKey) }
}

enum CardDigest {
    static func of(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func valid(_ hash: String) -> Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct CardResource: Decodable, Sendable {
    let name: String
    let bytes: Int
    let sha256: String

    var path: String { "files/\(sha256)/\(name)" }

    func matches(_ data: Data) -> Bool {
        data.count == bytes && CardDigest.of(data) == sha256
    }
}

struct CardServiceManifest: Decodable, Sendable {
    struct Recognition: Decodable, Sendable {
        let model: String
        let preprocess: String
        let dimension: Int
        let thresholdVersion: String
        let thresholds: CardThresholds
        let allowAutomatic: Bool?
        let vectors: CardResource
        let regions: CardResource

        func compatible(count: Int) -> Bool {
            model == CardIndex.checkpoint && preprocess == CardIndex.preprocessing &&
            dimension == CardIndex.dimension && thresholdVersion.utf8.count == 12 && thresholds.valid &&
            vectors.name == "vectors.f16" && vectors.bytes == count * CardIndex.dimension * 2 &&
            regions.name == "regions.u8" && regions.bytes == count * CardIndex.regionCount &&
            CardDigest.valid(vectors.sha256) && CardDigest.valid(regions.sha256)
        }
    }

    private struct Envelope: Decodable {
        let payload: Data
        let signature: Data
    }

    static let maximumBytes = 512 * 1024
    let format: Int
    let releaseID: String
    let visibility: String
    let issuedAt: Int64
    let expiresAt: Int64
    let count: Int
    let catalog: CardResource
    let recognition: Recognition?
    let revokedArtworkIDs: Set<String>
    let revokedHashes: Set<String>

    var expiry: Date { Date(timeIntervalSince1970: TimeInterval(expiresAt)) }

    // Verify the exact bytes the publisher signed. Re-encoding JSON would change them.
    static func verify(_ envelope: Data, key: Data, now: Date, allowExpired: Bool = false) throws -> Self {
        let decoder = JSONDecoder()
        guard envelope.count <= maximumBytes,
              let signed = try? decoder.decode(Envelope.self, from: envelope),
              let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
              verifier.isValidSignature(signed.signature, for: signed.payload),
              let release = try? decoder.decode(Self.self, from: signed.payload),
              release.format == 2, release.visibility == "approved",
              UUID(uuidString: release.releaseID) != nil,
              (1...30_000).contains(release.count),
              release.issuedAt > 0, Double(release.issuedAt) <= now.timeIntervalSince1970 + 300,
              release.expiresAt > release.issuedAt, release.expiresAt - release.issuedAt <= 7 * 86_400,
              release.catalog.name == "catalog.json", (1...32_000_000).contains(release.catalog.bytes),
              CardDigest.valid(release.catalog.sha256),
              !release.revokedHashes.contains(release.catalog.sha256),
              release.revokedHashes.allSatisfy(CardDigest.valid),
              release.revokedArtworkIDs.allSatisfy({ UUID(uuidString: $0) != nil })
        else { throw CardServiceError.invalid }
        guard allowExpired || release.expiry > now else { throw CardServiceError.expired }
        return release
    }
}

struct CardRendition: Decodable, Sendable {
    let bytes: Int
    let width: Int
    let height: Int
    let sha256: String

    func valid(limit: Int) -> Bool {
        (4...4_000_000).contains(bytes) && (1...limit).contains(width) && (1...limit).contains(height)
            && CardDigest.valid(sha256)
    }

    func matches(_ data: Data) -> Bool {
        data.count == bytes && data.starts(with: [0xff, 0xd8]) && data.suffix(2).elementsEqual([0xff, 0xd9])
            && CardDigest.of(data) == sha256
    }
}

struct OnlineCardCatalog: Sendable {
    struct Entry: Decodable, Sendable {
        let artworkID: String
        let review: Bool
        let choices: [CardArtChoice]
        let thumb: CardRendition
        let display: CardRendition
        let availableUntil: Int64?
    }

    let manifest: CardServiceManifest
    let catalog: CardCatalog
    let entries: [Entry]
    let expiry: Date

    init(manifest: CardServiceManifest, data: Data, bundled: Bool = false) throws {
        guard manifest.catalog.matches(data),
              let rows = try? JSONDecoder().decode([Entry].self, from: data),
              rows.count == manifest.count else { throw CardServiceError.invalid }
        var end = bundled ? Date.distantFuture : manifest.expiry
        var lastID = ""
        var products = Set<String>()
        for row in rows {
            guard row.artworkID > lastID, row.thumb.valid(limit: 320), row.display.valid(limit: 1024),
                  !manifest.revokedArtworkIDs.contains(row.artworkID),
                  !manifest.revokedHashes.contains(row.thumb.sha256),
                  !manifest.revokedHashes.contains(row.display.sha256),
                  row.choices.allSatisfy({ products.insert($0.productID).inserted })
            else { throw CardServiceError.invalid }
            lastID = row.artworkID
            // Refresh the whole signed snapshot before its first individual grant expires.
            if let until = row.availableUntil { end = min(end, Date(timeIntervalSince1970: TimeInterval(until))) }
        }
        self.catalog = try CardCatalog(groups: rows.map {
            CardArtGroup(artworkID: $0.artworkID, choices: $0.choices, review: $0.review)
        })
        self.entries = rows
        self.manifest = manifest
        self.expiry = end
    }

    func image(_ id: String, thumbnail: Bool) -> CardRendition? {
        guard let i = catalog.locations[id] else { return nil }
        return thumbnail ? entries[i].thumb : entries[i].display
    }
}

/// Only loaded from the signed app bundle. The seven-day freshness check applies
/// to network releases, while individual expiry dates still apply to this copy.
struct BundledCardIndex: Sendable {
    let catalog: OnlineCardCatalog
    let resources: [String: Data]

    init(url: URL, key: Data, now: Date) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let files = try PropertyListDecoder().decode([String: Data].self, from: data)
        guard files.count == 4, let envelope = files["manifest"], let rows = files["catalog"],
              let vectors = files["vectors"], let regions = files["regions"] else {
            throw CardServiceError.invalid
        }
        let manifest = try CardServiceManifest.verify(envelope, key: key, now: now, allowExpired: true)
        guard let rec = manifest.recognition, rec.compatible(count: manifest.count),
              !manifest.revokedHashes.contains(rec.vectors.sha256),
              !manifest.revokedHashes.contains(rec.regions.sha256),
              rec.vectors.matches(vectors), rec.regions.matches(regions) else {
            throw CardServiceError.invalid
        }
        catalog = try OnlineCardCatalog(manifest: manifest, data: rows, bundled: true)
        resources = [manifest.catalog.sha256: rows, rec.vectors.sha256: vectors, rec.regions.sha256: regions]
    }
}
