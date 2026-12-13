import XCTest
import Foundation
@testable import Puro

/// Phase build-7：标的搜索缓存（TTL、磁盘复用）。
final class InstrumentSearchCacheTests: XCTestCase {

    private func makeFileURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("instrument-search-cache-\(UUID().uuidString).json")
    }

    private let suggestion = InstrumentSuggestion(
        code: "600519",
        name: "贵州茅台",
        kind: .stock,
        marketLabel: "沪A"
    )

    func testRoundTripPersistsAcrossInstances() async {
        let url = makeFileURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let now = Date()

        let first = InstrumentSearchCache(fileURL: url, now: { now })
        await first.store([suggestion], for: "600519")
        let immediate = await first.suggestions(for: "600519")
        XCTAssertEqual(immediate?.first?.code, "600519")

        let second = InstrumentSearchCache(fileURL: url, now: { now })
        let reloaded = await second.suggestions(for: "600519")
        XCTAssertEqual(reloaded?.first?.name, "贵州茅台")
    }

    func testExpiredEntryIsIgnored() async {
        let url = makeFileURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let now = Date()

        let writer = InstrumentSearchCache(ttl: 60, fileURL: url, now: { now })
        await writer.store([suggestion], for: "600519")

        let reader = InstrumentSearchCache(
            ttl: 60,
            fileURL: url,
            now: { now.addingTimeInterval(120) }
        )
        let expired = await reader.suggestions(for: "600519")
        XCTAssertNil(expired)
    }

    func testEmptySuggestionsAreNotCached() async {
        let url = makeFileURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = InstrumentSearchCache(fileURL: url, now: { Date() })
        await cache.store([], for: "nothing")
        let value = await cache.suggestions(for: "nothing")
        XCTAssertNil(value)
    }
}
