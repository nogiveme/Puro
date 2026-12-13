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

        let service = QuoteService()
        let results = (try? await service.searchInstruments(keyword: query)) ?? []
        guard !Task.isCancelled, activeQuery == query else { return }

        suggestions = results
        didSearch = true

        guard let exact = results.first(where: { $0.code == query }) else {
            quote = nil
            return
        }

        let fetched = try? await service.fetchQuote(ticker: exact.code, kind: exact.kind)
        guard !Task.isCancelled, activeQuery == query else { return }
        quote = fetched
    }
}
