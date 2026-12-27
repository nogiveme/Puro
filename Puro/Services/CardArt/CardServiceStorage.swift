import Foundation

/// Catalog and features survive cache pressure. Display data is disposable and never backed up.
struct CardServiceStorage: Sendable {
    struct State: Codable, Sendable {
        var current: Data?
        var previous: Data?
        // Remember a verified revocation even if downloading its replacement catalog fails.
        var newest: Data?
        var etag: String?
        var checkedAt: Date?
    }

    let directory: URL
    let images: URL
    var namespace = "default"
    var imageLimit = 32 * 1024 * 1024
    // Cache pressure can only remove files behind our back. Recount when the
    // estimated size reaches the limit instead of scanning on every thumbnail.
    private(set) var estimatedBytes: Int?
    private var stateFile: URL { directory.appendingPathComponent("selection-\(namespace).json") }

    func readState() -> State {
        guard let data = try? Data(contentsOf: stateFile),
              let state = try? JSONDecoder().decode(State.self, from: data) else { return State() }
        return state
    }

    private func prepare(_ directory: URL) throws {
        var url = directory
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try url.setResourceValues(attributes)
    }

    func save(_ state: State) throws {
        try prepare(directory)
        try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
    }

    func resource(_ file: CardResource) -> Data? {
        let url = directory.appendingPathComponent(file.sha256)
        guard let bytes = try? Data(contentsOf: url), file.matches(bytes) else { return nil }
        return bytes
    }

    func store(_ data: Data, as file: CardResource) throws {
        guard file.matches(data) else { throw CardServiceError.invalid }
        try prepare(directory)
        try data.write(to: directory.appendingPathComponent(file.sha256), options: .atomic)
    }

    func image(_ image: CardRendition) -> Data? {
        let url = images.appendingPathComponent(image.sha256)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard image.matches(data) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    mutating func cache(_ data: Data, as image: CardRendition, thumbnails: Set<String>,
                        preferred: Set<String>) throws {
        let url = images.appendingPathComponent(image.sha256)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try prepare(images)
        try data.write(to: url, options: .atomic)
        if let estimate = estimatedBytes {
            estimatedBytes = estimate + data.count
            if estimate + data.count <= imageLimit { return }
        }
        let files = contents(images)
        var cost = files.reduce(0) { $0 + $1.bytes }
        defer { estimatedBytes = cost }
        guard cost > imageLimit else { return }
        func priority(_ url: URL) -> Int {
            let hash = url.lastPathComponent
            if preferred.contains(hash) { return 2 }
            return thumbnails.contains(hash) ? 0 : 1
        }
        let oldest = files.sorted { a, b in
            let first = priority(a.url), second = priority(b.url)
            return first == second ? a.lastUsed < b.lastUsed : first < second
        }
        for file in oldest where cost > imageLimit - imageLimit / 16 {
            try FileManager.default.removeItem(at: file.url)
            cost -= file.bytes
        }
    }

    func prune(keeping manifests: [CardServiceManifest], images allowed: Set<String>) {
        let keys = Set(manifests.flatMap { release in
            [release.catalog.sha256, release.recognition?.vectors.sha256, release.recognition?.regions.sha256]
                .compactMap { $0 }
        })
        for item in contents(directory) where item.url.lastPathComponent != stateFile.lastPathComponent
            && !keys.contains(item.url.lastPathComponent) {
            try? FileManager.default.removeItem(at: item.url)
        }
        for item in contents(images) where !allowed.contains(item.url.lastPathComponent) {
            try? FileManager.default.removeItem(at: item.url)
        }
    }

    mutating func clearImages() throws {
        if FileManager.default.fileExists(atPath: images.path) {
            try FileManager.default.removeItem(at: images)
        }
        estimatedBytes = 0
    }

    var indexBytes: Int64 { contents(directory).reduce(0) { $0 + Int64($1.bytes) } }
    var cacheBytes: Int64 { contents(images).reduce(0) { $0 + Int64($1.bytes) } }

    private func contents(_ url: URL) -> [(url: URL, bytes: Int, lastUsed: Date)] {
        let fields: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(fields))
        return (files ?? []).compactMap { file in
            guard let info = try? file.resourceValues(forKeys: fields), info.isRegularFile == true else { return nil }
            return (file, info.fileSize ?? 0, info.contentModificationDate ?? .distantPast)
        }
    }
}
