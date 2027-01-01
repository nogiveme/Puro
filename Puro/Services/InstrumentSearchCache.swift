import Foundation

/// 标的搜索建议的磁盘缓存：更新频率低，默认保留 7 天。
/// 命中缓存时不再请求搜索接口；额度满了淘汰最旧的条目。
actor InstrumentSearchCache {
    static let shared = InstrumentSearchCache()

    private struct Entry: Codable {
        let suggestions: [InstrumentSuggestion]
        let storedAt: Date
    }

    private let ttl: TimeInterval
    private let maxEntries: Int
    private let fileURL: URL?
    private let now: @Sendable () -> Date
    private var entries: [String: Entry] = [:]
    private var didLoad = false

    init(
        ttl: TimeInterval = 7 * 24 * 3600,
        maxEntries: Int = 300,
        fileURL: URL? = InstrumentSearchCache.defaultFileURL,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.ttl = ttl
        self.maxEntries = maxEntries
        self.fileURL = fileURL
        self.now = now
    }

    func suggestions(for key: String) -> [InstrumentSuggestion]? {
        loadIfNeeded()
        guard let entry = entries[key] else { return nil }
        guard now().timeIntervalSince(entry.storedAt) <= ttl else {
            entries[key] = nil
            persist()
            return nil
        }
        return entry.suggestions
    }

    func store(_ suggestions: [InstrumentSuggestion], for key: String) {
        guard !suggestions.isEmpty else { return }
        loadIfNeeded()
        entries[key] = Entry(suggestions: suggestions, storedAt: now())
        trimIfNeeded()
        persist()
    }

    // MARK: Disk

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("puro-instrument-search-cache-v2.json")
    }

    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        guard let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else {
            return
        }
        let cutoff = now().addingTimeInterval(-ttl)
        entries = decoded.filter { $0.value.storedAt >= cutoff }
    }

    private func trimIfNeeded() {
        guard entries.count > maxEntries else { return }
        let overflow = entries.count - maxEntries
        let oldest = entries.sorted { $0.value.storedAt < $1.value.storedAt }.prefix(overflow)
        for (key, _) in oldest {
            entries[key] = nil
        }
    }

    private func persist() {
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}
