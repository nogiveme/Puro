import Foundation
import Observation
import SwiftData

/// 行情内存缓存：刷新后驱动首页/投资页重新渲染。
@MainActor
@Observable
final class QuoteStore {
    var quotes: [String: QuoteResult] = [:]
    var lastUpdated: Date?
    var errorMessage: String?
    var isRefreshing = false

    func quote(for account: AssetAccount) -> QuoteResult? {
        guard let quote = quotes[account.quoteKey],
              account.holdingCheckedAt == nil || quote.updatedAt == account.quoteFetchedAt else { return nil }
        return quote
    }

    func clear() {
        quotes.removeAll()
        lastUpdated = nil
        errorMessage = nil
    }
}

/// 刷新编排：并发拉行情 → 回主线程写库 → 更新缓存。
@MainActor
enum QuoteCoordinator {
    @discardableResult
    static func refresh(
        accounts: [AssetAccount],
        store: QuoteStore,
        context: ModelContext,
        service: QuoteService = QuoteService()
    ) async -> Int {
        let targets = accounts.filter {
            !$0.isArchived && $0.category == .investment && !$0.ticker.isEmpty
        }
        guard !targets.isEmpty, !store.isRefreshing else { return 0 }

        store.isRefreshing = true
        store.errorMessage = nil
        defer { store.isRefreshing = false }

        // 同一只证券可以在多个券商持有。基金与股票即使同码也分开查询。
        var requests: [String: (ticker: String, kind: InstrumentKind)] = [:]
        var versions: [UUID: Date] = [:]
        for account in targets {
            requests[account.quoteKey] = (account.ticker, account.usesExchangeQuotes ? .stock : .fund)
            versions[account.id] = account.updatedAt
        }

        let results: [String: QuoteResult] = await withTaskGroup(
            of: (String, QuoteResult?).self
        ) { group in
            for (key, request) in requests {
                group.addTask {
                    let quote = try? await service.fetchQuote(
                        ticker: request.ticker,
                        kind: request.kind
                    )
                    return (key, quote)
                }
            }
            var collected: [String: QuoteResult] = [:]
            for await (ticker, quote) in group {
                if let quote {
                    collected[ticker] = quote
                }
            }
            return collected
        }

        guard !results.isEmpty else {
            store.errorMessage = "行情刷新失败，请检查网络后重试"
            return 0
        }

        do {
            // 请求在途时用户可能已经改动或校准持仓。
            let edit = ModelContext(context.container)
            edit.autosaveEnabled = false
            let current = try edit.fetch(FetchDescriptor<AssetAccount>())
            let unchanged = current.filter { !$0.isArchived && versions[$0.id] == $0.updatedAt }
            try LedgerEngine.applyQuotes(results, to: unchanged, context: edit)
        } catch {
            store.errorMessage = error.localizedDescription
        }

        store.quotes.merge(results) { _, new in new }
        store.lastUpdated = Date()

        let failed = requests.count - results.count
        if failed > 0 {
            store.errorMessage = "\(failed) 个标的刷新失败，已更新成功部分"
        }
        return results.count
    }
}

/// 下拉刷新的桥接对象：View 的 `.refreshable` 闭包是 @Sendable 的，
/// 只捕获这个 MainActor 控制器，避免把非 Sendable 的 View/ModelContext 带过隔离边界。
@MainActor
@Observable
final class QuoteRefreshController {
    private var store: QuoteStore?
    private var context: ModelContext?

    func attach(quoteStore: QuoteStore, context: ModelContext) {
        self.store = quoteStore
        self.context = context
    }

    func refresh() async {
        guard let store, let context else { return }
        do {
            let descriptor = FetchDescriptor<AssetAccount>(
                sortBy: [SortDescriptor(\.sortOrder)]
            )
            let accounts = try context.fetch(descriptor)
            await QuoteCoordinator.refresh(
                accounts: accounts,
                store: store,
                context: context
            )
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }
}
