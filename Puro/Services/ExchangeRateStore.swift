import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 每 1 元人民币可兑换的外币数量及其报价日期。
struct ExchangeRate: Codable, Equatable, Sendable {
    let rate: Double
    let date: String

    fileprivate var isValid: Bool {
        guard rate.isFinite, rate > 0, date.count == 10 else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let day = formatter.date(from: date) else { return false }
        return formatter.string(from: day) == date
    }
}

/// 汇率只用于显示。请求固定包含全部支持的外币，不包含用户选择或账本数据。
@MainActor
@Observable
final class ExchangeRateStore {
    private struct Quote: Decodable {
        let base: String
        let quote: String
        let rate: Double
        let date: String
    }

    private struct Entry: Codable {
        let value: ExchangeRate
        let fetchedAt: Date
    }

    private static let cacheKey = "puro.exchangeRates.CNY.v1"
    private static let currencies = AppCurrency.allCases.filter { $0 != .cny }.map(\.rawValue)
    private let defaults: UserDefaults
    private let now: () -> Date
    private let load: @MainActor (URLRequest) async throws -> (Data, URLResponse)
    private var rates: [String: Entry] = [:]
    private var selected: AppCurrency = .cny
    private var retryAfter = Date.distantPast
    private var request: Task<Void, Never>?
    private(set) var refreshFailed = false
    var isRefreshing: Bool { request != nil }

    init(
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        load: @escaping @MainActor (URLRequest) async throws -> (Data, URLResponse) = {
            try await URLSession.shared.data(for: $0)
        }
    ) {
        self.defaults = defaults
        self.now = now
        self.load = load
        if let data = defaults.data(forKey: Self.cacheKey),
           let cached = try? JSONDecoder().decode([String: Entry].self, from: data) {
            rates = cached.filter { Self.currencies.contains($0.key) && $0.value.value.isValid }
        }
    }

    func rate(for currency: AppCurrency) -> ExchangeRate? {
        rates[currency.rawValue]?.value
    }

    func refresh(for currency: AppCurrency, force: Bool = false) async {
        guard !Task.isCancelled else { return }
        selected = currency
        guard currency != .cny else {
            request?.cancel()
            request = nil
            refreshFailed = false
            return
        }

        // 切换外币时复用同一批报价，即使原调用者的 .task(id:) 已被取消。
        if let request {
            await request.value
            return
        }

        let current = now()
        if !force, let entry = rates[currency.rawValue], entry.fetchedAt <= current,
           current.timeIntervalSince(entry.fetchedAt) < 6 * 3600 {
            refreshFailed = false
            return
        }
        if !force, current < retryAfter {
            refreshFailed = true
            return
        }

        refreshFailed = false
        request = Task { await fetchRates() }
        await request?.value
    }

    private func fetchRates() async {
        do {
            try Task.checkCancellation()
            let codes = Self.currencies.joined(separator: ",")
            guard let url = URL(string: "https://api.frankfurter.dev/v2/rates?base=CNY&quotes=\(codes)")
            else { throw URLError(.badURL) }
            let (data, response) = try await load(URLRequest(url: url, timeoutInterval: 12))
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200
            else { throw URLError(.badServerResponse) }

            let quotes = try JSONDecoder().decode([Quote].self, from: data)
            var updated: [String: Entry] = [:]
            let fetchedAt = now()
            for row in quotes where row.base == "CNY" && Self.currencies.contains(row.quote) {
                let value = ExchangeRate(rate: row.rate, date: row.date)
                let previous = updated[row.quote] ?? rates[row.quote]
                guard value.isValid, row.date >= (previous?.value.date ?? "") else { continue }
                updated[row.quote] = Entry(value: value, fetchedAt: fetchedAt)
            }
            refreshFailed = updated[selected.rawValue] == nil
            if !updated.isEmpty {
                rates.merge(updated) { _, new in new }
                defaults.set(try JSONEncoder().encode(rates), forKey: Self.cacheKey)
            }
        } catch {
            // 切回人民币已取消这个请求，不能让它覆盖下一次刷新的状态。
            guard !Task.isCancelled else { return }
            refreshFailed = true
        }
        retryAfter = now().addingTimeInterval(60)
        request = nil
    }
}
