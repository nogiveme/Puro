import Foundation
import Observation

/// 账户编辑里的标的搜索状态：防抖由 `.task(id:)` 负责，这里只处理请求与过期结果。
@MainActor
@Observable
final class InstrumentSearchModel {
    var suggestions: [InstrumentSuggestion] = []
    var quote: QuoteResult?
    var isSearching = false
    var didSearch = false
    var prices: [String: Double] = [:]

    private var activeQuery = ""

    func search(_ raw: String) async {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        activeQuery = query

        guard query.count >= 2 else {
            suggestions = []
            quote = nil
            didSearch = false
            isSearching = false
            return
        }

        isSearching = true
        defer {
            if activeQuery == query {
                isSearching = false
            }
        }

        let cacheKey = query.lowercased()
        var results: [InstrumentSuggestion] = []

        if let cached = await InstrumentSearchCache.shared.suggestions(for: cacheKey) {
            results = cached
        } else {
            // 简单去抖，避免每个按键都打接口；缓存命中时立即返回。
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, activeQuery == query else { return }

            let service = QuoteService()
            results = (try? await service.searchInstruments(keyword: query)) ?? []
            guard !Task.isCancelled, activeQuery == query else { return }

            if !results.isEmpty {
                await InstrumentSearchCache.shared.store(results, for: cacheKey)
            }
        }

        guard activeQuery == query else { return }
        suggestions = results
        didSearch = true
        await loadPrices(for: results)

        guard activeQuery == query else { return }
        guard let exact = results.first(where: { $0.code == query }) else {
            quote = nil
            return
        }

        let fetched = try? await QuoteService().fetchQuote(ticker: exact.code, kind: exact.kind)
        guard !Task.isCancelled, activeQuery == query else { return }
        quote = fetched
    }

    /// 为结果列表补价格（最多 5 个），失败时留空由 UI 显示占位。
    private func loadPrices(for suggestions: [InstrumentSuggestion]) async {
        let targets = Array(suggestions.prefix(5))
        guard !targets.isEmpty else { return }
        let service = QuoteService()
        let fetched: [String: Double] = await withTaskGroup(of: (String, Double?).self) { group in
            for item in targets {
                group.addTask {
                    let quote = try? await service.fetchQuote(ticker: item.code, kind: item.kind)
                    return (item.code, quote?.price)
                }
            }
            var result: [String: Double] = [:]
            for await (code, price) in group {
                if let price {
                    result[code] = price
                }
            }
            return result
        }
        guard !Task.isCancelled else { return }
        prices.merge(fetched) { _, new in new }
    }
}
