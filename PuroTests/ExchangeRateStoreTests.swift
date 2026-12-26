import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import Puro

@MainActor
final class ExchangeRateStoreTests {
    private let payload = """
    [
        {"date":"2026-12-23","base":"CNY","quote":"USD","rate":0.14919},
        {"date":"2026-12-22","base":"CNY","quote":"JPY","rate":22.34}
    ]
    """

    private let suite = "ExchangeRateStoreTests-\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    deinit {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func response(_ request: URLRequest, body: String, status: Int = 200) -> (Data, URLResponse) {
        let http = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), http)
    }

    @Test
    func testCNYSkipsNetworkAndForeignCurrenciesShareOneRequest() async {
        var requests: [URLRequest] = []
        let store = ExchangeRateStore(defaults: defaults, load: { request in
            requests.append(request)
            await Task.yield()
            return self.response(request, body: self.payload)
        })
        await store.refresh(for: .cny, force: true)
        #expect(requests.isEmpty)

        let first = Task { await store.refresh(for: .usd) }
        let second = Task { await store.refresh(for: .jpy) }
        await first.value
        await second.value
        let codes = AppCurrency.allCases.filter { $0 != .cny }.map(\.rawValue).joined(separator: ",")
        #expect(requests.count == 1)
        #expect(requests.first?.url?.absoluteString == "https://api.frankfurter.dev/v2/rates?base=CNY&quotes=\(codes)")
        #expect(requests.first?.httpBody == nil)
        #expect(store.rate(for: .usd) == ExchangeRate(rate: 0.14919, date: "2026-12-23"))
        #expect(store.rate(for: .jpy) == ExchangeRate(rate: 22.34, date: "2026-12-22"))
        #expect(store.rate(for: .eur) == nil)
        #expect(!store.refreshFailed)
        #expect(!store.isRefreshing)
    }

    @Test
    func testCacheSurvivesRestartAndExpiredRatesRemainAvailableOffline() async {
        var now = Date()
        let writer = ExchangeRateStore(defaults: defaults, now: { now }) { request in
            self.response(request, body: self.payload)
        }
        await writer.refresh(for: .usd)
        var attempts = 0
        let reader = ExchangeRateStore(defaults: defaults, now: { now }) { _ in
            attempts += 1
            throw URLError(.notConnectedToInternet)
        }
        await reader.refresh(for: .jpy)
        #expect(attempts == 0)
        #expect(reader.rate(for: .jpy)?.rate == 22.34)
        now = now.addingTimeInterval(7 * 3600)
        await reader.refresh(for: .usd)
        await reader.refresh(for: .usd)
        #expect(attempts == 1)
        #expect(reader.refreshFailed)
        #expect(reader.rate(for: .usd)?.rate == 0.14919)
        await reader.refresh(for: .usd, force: true)
        #expect(attempts == 2)
    }

    @Test
    func testFirstRequestOfflineFallsBackToCNYUntilManualRefreshSucceeds() async {
        var attempts = 0
        let store = ExchangeRateStore(defaults: defaults, load: { request in
            attempts += 1
            if attempts == 1 { throw URLError(.notConnectedToInternet) }
            return self.response(request, body: self.payload)
        })
        await store.refresh(for: .usd)
        #expect(store.refreshFailed)
        let fallback = DisplayCurrency(.usd, rate: store.rate(for: .usd)?.rate)
        #expect(fallback.formatted(100) == "¥100")
        await store.refresh(for: .usd, force: true)
        #expect(!store.refreshFailed)
        let converted = DisplayCurrency(.usd, rate: store.rate(for: .usd)?.rate)
        #expect(converted.formatted(100) == "$14.92")
    }

    @Test
    func testInvalidOrOlderQuotesDoNotReplaceValidValues() async {
        let partial = """
        [
            {"date":"2026-12-21","base":"CNY","quote":"USD","rate":0.01},
            {"date":"2026-12-24","base":"EUR","quote":"USD","rate":1.1},
            {"date":"2026-12-24","base":"CNY","quote":"USD","rate":0},
            {"date":"2026-02-31","base":"CNY","quote":"HKD","rate":1.1},
            {"date":"2026-12-24","base":"CNY","quote":"JPY","rate":22.56}
        ]
        """
        var replies = [(payload, 200), (partial, 200), ("not JSON", 200), (payload, 503)]
        let store = ExchangeRateStore(defaults: defaults, load: { request in
            let (body, status) = replies.removeFirst()
            return self.response(request, body: body, status: status)
        })
        await store.refresh(for: .usd)
        await store.refresh(for: .usd, force: true)
        #expect(store.refreshFailed)
        #expect(store.rate(for: .usd)?.rate == 0.14919)
        #expect(store.rate(for: .jpy)?.rate == 22.56)
        #expect(store.rate(for: .hkd) == nil)
        await store.refresh(for: .eur, force: true)
        #expect(store.refreshFailed)
        #expect(store.rate(for: .eur) == nil)
        await store.refresh(for: .usd, force: true)
        #expect(store.refreshFailed)
        #expect(store.rate(for: .usd)?.rate == 0.14919)
    }

    @Test
    func testSwitchingBackToCNYCancelsPendingRequest() async {
        let store = ExchangeRateStore(defaults: defaults, load: { request in
            try await Task.sleep(for: .seconds(5))
            return self.response(request, body: self.payload)
        })
        let pending = Task { await store.refresh(for: .usd) }
        while !store.isRefreshing { await Task.yield() }
        await store.refresh(for: .cny)
        await pending.value
        #expect(!store.isRefreshing)
        #expect(!store.refreshFailed)
        #expect(store.rate(for: .usd) == nil)
    }
}
