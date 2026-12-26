import Foundation
import CryptoKit

struct CardPack: Sendable {
    static let maximumSize = 1_073_741_824

    struct Manifest: Decodable, Sendable {
        struct Part: Decodable, Sendable {
            let name: String
            let length: Int
            let sha256: String
        }

        let format: Int
        let model: String
        let preprocess: String
        let dimension: Int
        let count: Int
        let snapshot: String
        let scope: String
        let imageSet: String
        let visibility: String
        let mapping: String
        let thresholdVersion: String
        let thresholds: CardThresholds
        let files: [Part]

        func validate() throws {
            guard format == 1, model == CardIndex.checkpoint, preprocess == CardIndex.preprocessing,
                  dimension == CardIndex.dimension else { throw CardArtFailure.incompatible }
            guard (1...30_000).contains(count), thresholds.valid,
                  ["local", "approved"].contains(visibility), ["all", "cn", "seven"].contains(scope),
                  [snapshot, imageSet, mapping].allSatisfy(CardPack.isDigest),
                  thresholdVersion.utf8.count == 12,
                  files.map(\.name) == ["catalog.json", "vectors.f16", "regions.u8", "art.dat"],
                  files.allSatisfy({ (1...maximumSize).contains($0.length) && CardPack.isDigest($0.sha256) }),
                  files[0].length <= 32_000_000, files[1].length == count * dimension * 2,
                  files[2].length == count * CardIndex.regionCount else { throw CardArtFailure.invalidPack }
        }
    }

    let url: URL
    let manifest: Manifest
    let index: CardIndex
    private let imageStart: UInt64

    private static func isDigest(_ s: String) -> Bool {
        s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func read(_ file: FileHandle, _ size: Int) throws -> Data {
        guard let data = try file.read(upToCount: size), data.count == size else { throw CardArtFailure.invalidPack }
        return data
    }

    private static func section(_ file: FileHandle, _ part: Manifest.Part) throws -> Data {
        let data = try read(file, part.length)
        guard hex(SHA256.hash(data: data)) == part.sha256 else { throw CardArtFailure.invalidPack }
        return data
    }

    init(_ url: URL, verifyImages: Bool) throws {
        self.url = url
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        try file.seek(toOffset: 0)
        guard size <= Self.maximumSize, try Self.read(file, 8) == Data("PUROART1".utf8)
        else { throw CardArtFailure.invalidPack }
        let headerSize = try Self.read(file, 4).withUnsafeBytes {
            Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)))
        }
        guard (1...65_536).contains(headerSize) else { throw CardArtFailure.invalidPack }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Manifest.self, from: Self.read(file, headerSize))
        try header.validate()
        let parts = header.files
        guard 12 + headerSize + parts.reduce(0, { $0 + $1.length }) == size else { throw CardArtFailure.invalidPack }
        manifest = header
        let groups = try decoder.decode([CardArtGroup].self, from: Self.section(file, parts[0]))
        guard groups.count == header.count else { throw CardArtFailure.invalidPack }
        let vectorData = try Self.section(file, parts[1])
        let vectors = vectorData.withUnsafeBytes { bytes -> [Float] in
            var result: [Float] = []
            result.reserveCapacity(vectorData.count / 2)
            for i in stride(from: 0, to: vectorData.count, by: 2) {
                let bits = UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt16.self))
                result.append(Float(Float16(bitPattern: bits)))
            }
            return result
        }
        index = try CardIndex(groups: groups, thresholds: header.thresholds, vectors: vectors,
                              regions: Array(Self.section(file, parts[2])))
        imageStart = try file.offset()
        // Validate the complete pack before switching. Later launches read only the
        // small index. Each visible JPEG is verified again on first use.
        var total = 0
        var digest = SHA256()
        for group in groups {
            try Task.checkCancellation()
            guard group.offset == total, (4...4_000_000).contains(group.length),
                  Self.isDigest(group.imageHash) else { throw CardArtFailure.invalidPack }
            total += group.length
            if verifyImages {
                let bytes = try Self.image(file, group)
                digest.update(data: bytes)
            }
        }
        guard total == parts[3].length, !verifyImages || Self.hex(digest.finalize()) == parts[3].sha256
        else { throw CardArtFailure.invalidPack }
    }

    private static func image(_ file: FileHandle, _ group: CardArtGroup) throws -> Data {
        let bytes = try read(file, group.length)
        guard bytes.starts(with: [0xff, 0xd8]), bytes.suffix(2).elementsEqual([0xff, 0xd9]),
              hex(SHA256.hash(data: bytes)) == group.imageHash else { throw CardArtFailure.invalidPack }
        return bytes
    }

    func imageData(for id: String) throws -> Data {
        guard let row = index.locations[id] else { throw CardArtFailure.missingArt }
        let group = index.groups[row]
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: imageStart + UInt64(group.offset))
        return try Self.image(file, group)
    }
}

// The only mutable file is the tiny atomic pointer. A failed install never
// overwrites either the active pack or the previous version.
struct CardPackLibrary: Sendable {
    private struct Selection: Codable {
        let active: UUID
        let previous: UUID?
    }
    let directory: URL
    let bundled: URL?

    private var pointer: URL { directory.appendingPathComponent("selection.json") }
    private func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".purocards") }
    private var selection: Selection? {
        guard let data = try? Data(contentsOf: pointer) else { return nil }
        return try? JSONDecoder().decode(Selection.self, from: data)
    }
    var canRevert: Bool {
        guard let current = selection else { return false }
        return current.previous != nil || bundled != nil
    }

    func load() throws -> CardPack {
        if let current = selection {
            do { return try CardPack(url(current.active), verifyImages: false) }
            catch is CancellationError { throw CancellationError() }
            catch { return try revert() }
        }
        guard let bundled else { throw CardArtFailure.missing }
        return try CardPack(bundled, verifyImages: false)
    }

    func install(from source: URL) throws -> CardPack {
        let fm = FileManager.default
        var folder = directory
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        let stream = try FileHandle(forReadingFrom: source)
        defer { try? stream.close() }
        let size = try stream.seekToEnd()
        guard (13...UInt64(CardPack.maximumSize)).contains(size) else { throw CardArtFailure.invalidPack }
        try stream.seek(toOffset: 0)
        let next = Selection(active: UUID(), previous: selection?.active)
        let destination = url(next.active)
        guard fm.createFile(atPath: destination.path, contents: nil) else { throw CardArtFailure.noSpace }
        do {
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            var remaining = Int(size)
            while remaining > 0 {
                try Task.checkCancellation()
                guard let bytes = try stream.read(upToCount: min(remaining, 1_048_576)), !bytes.isEmpty
                else { throw CardArtFailure.invalidPack }
                try output.write(contentsOf: bytes)
                remaining -= bytes.count
            }
            try output.close()
            let pack = try CardPack(destination, verifyImages: true)
            try Task.checkCancellation()
            try select(next)
            return pack
        } catch {
            try? fm.removeItem(at: destination)
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace { throw CardArtFailure.noSpace }
            throw error
        }
    }

    func revert() throws -> CardPack {
        if let previous = selection?.previous {
            let pack = try CardPack(url(previous), verifyImages: true)
            try select(Selection(active: previous, previous: nil))
            return pack
        }
        guard let bundled else { throw CardArtFailure.invalidPack }
        let pack = try CardPack(bundled, verifyImages: true)
        try select(nil)
        return pack
    }

    private func select(_ next: Selection?) throws {
        if let next {
            try JSONEncoder().encode(next).write(to: pointer, options: .atomic)
        } else {
            try FileManager.default.removeItem(at: pointer)
        }
        let keep = [next?.active, next?.previous].compactMap { $0 }.map { url($0).lastPathComponent }
        for file in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            where file.pathExtension == "purocards" && !keep.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
