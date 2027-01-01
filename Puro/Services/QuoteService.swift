import Foundation
import CoreFoundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Result

/// 一次行情结果；只含值类型，可安全跨 actor 传递。
struct QuoteResult: Sendable, Equatable {
    let ticker: String
    let name: String
    let price: Double
    let previousClose: Double
    let changePercent: Double
    var sparkline: [Double]
    let updatedAt: Date
}

enum InstrumentKind: String, Codable, Sendable {
    case stock
    case fund
}

/// 标的搜索建议（代码 / 名称 / 类型），用于账户编辑时自动补全。
struct InstrumentSuggestion: Identifiable, Codable, Equatable, Sendable {
    let code: String
    let name: String
    let kind: InstrumentKind
    let marketLabel: String

    var id: String { code + "-" + kind.rawValue }

    // 场内 ETF 用股票行情，但持仓类型仍是基金。
    var holdingType: InvestmentSubType {
        kind == .fund || HoldingsMarket.isETF(code) ? .fund : .stock
    }
}

enum QuoteError: LocalizedError, Sendable, Equatable {
    case invalidTicker
    case httpStatus(Int)
    case parseFailed

    var errorDescription: String? {
        switch self {
        case .invalidTicker: "标的代码格式不正确"
        case .httpStatus(let code): "行情接口返回 \(code)"
        case .parseFailed: "行情数据解析失败"
        }
    }
}

// MARK: - Market symbol

struct MarketSymbol: Sendable {
    let code: String

    init(ticker: String) {
        self.code = ticker.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// 腾讯行情代码：sh600519 / sz000001 / bj430047。
    var tencentSymbol: String {
        if code.hasPrefix("6") || code.hasPrefix("5") || code.hasPrefix("9") {
            return "sh" + code
        }
        if code.hasPrefix("4") || code.hasPrefix("8") {
            return "bj" + code
        }
        return "sz" + code
    }

    /// 东财 secid：1.600519 / 0.000001。
    var eastmoneySecID: String {
        if code.hasPrefix("6") || code.hasPrefix("5") || code.hasPrefix("9") {
            return "1." + code
        }
        return "0." + code
    }
}

// MARK: - Text decoding

enum TextDecoding {
    /// 腾讯接口使用 GBK/GB18030；失败时退回 UTF-8。
    static func gbkString(from data: Data) -> String? {
        let encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let text = String(data: data, encoding: encoding), !text.isEmpty {
            return text
        }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Parsers（纯函数，离线可测）

enum QuoteParser {

    // MARK: Tencent quote

    /// 解析 `v_sh600519="1~贵州茅台~600519~1542.00~1525.52~..."`。
    static func tencentQuote(from text: String, ticker: String) -> QuoteResult? {
        guard let equalIndex = text.firstIndex(of: "=") else { return nil }
        let raw = String(text[text.index(after: equalIndex)...])
        let trimmed = raw.trimmingCharacters(
            in: CharacterSet(charactersIn: "\";\r\n ")
        )
        let fields = trimmed.components(separatedBy: "~")
        guard fields.count > 32,
              fields[1].isEmpty == false,
              let price = Double(fields[3]),
              let previousClose = Double(fields[4]),
              let changePercent = Double(fields[32]),
              price > 0
        else { return nil }

        return QuoteResult(
            ticker: ticker,
            name: fields[1],
            price: price,
            previousClose: previousClose,
            changePercent: changePercent,
            sparkline: [],
            updatedAt: Date()
        )
    }

    // MARK: Eastmoney kline

    private struct EastmoneyKlineResponse: Decodable {
        struct Payload: Decodable {
            let klines: [String]?
        }
        let data: Payload?
    }

    /// 东财 K 线：`data.klines = ["2026-12-11,1538.68,1542.00,1550.00,..."]`，收盘价在第 3 列。
    static func eastmoneyCloses(from data: Data) -> [Double] {
        guard let response = try? JSONDecoder().decode(EastmoneyKlineResponse.self, from: data),
              let klines = response.data?.klines
        else { return [] }
        return klines.compactMap { line in
            let parts = line.components(separatedBy: ",")
            guard parts.count >= 3, let close = Double(parts[2]), close > 0 else {
                return nil
            }
            return close
        }
    }

    // MARK: Tencent kline（东财不可达时的回退）

    private struct TencentKlineResponse: Decodable {
        struct Payload: Decodable {
            let qfqday: [[String]]?
            let day: [[String]]?
        }
        let data: [String: Payload]?
    }

    /// 腾讯 K 线：`data.sh600519.qfqday = [[日期, 开, 收, 高, 低, 量], ...]`。
    static func tencentCloses(from data: Data) -> [Double] {
        guard let response = try? JSONDecoder().decode(TencentKlineResponse.self, from: data),
              let payload = response.data?.values.first
        else { return [] }
        let rows = payload.qfqday ?? payload.day ?? []
        return rows.compactMap { row in
            guard row.count >= 3, let close = Double(row[2]), close > 0 else {
                return nil
            }
            return close
        }
    }

    // MARK: Eastmoney instrument search

    private struct EastmoneySearchResponse: Decodable {
        struct Table: Decodable {
            let Data: [Row]?
        }
        struct Row: Decodable {
            let Code: String?
            let Name: String?
            let Classify: String?
            let SecurityTypeName: String?
        }
        let QuotationCodeTable: Table?
    }

    static func eastmoneySearch(from data: Data) -> [InstrumentSuggestion] {
        guard let response = try? JSONDecoder().decode(EastmoneySearchResponse.self, from: data),
              let rows = response.QuotationCodeTable?.Data
        else { return [] }

        var seen = Set<String>()
        return rows.compactMap { row -> InstrumentSuggestion? in
            guard let code = row.Code?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !code.isEmpty,
                  let name = row.Name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty
            else { return nil }

            let classify = (row.Classify ?? "").lowercased()
            let kind: InstrumentKind
            if classify.contains("otcfund") || HoldingsMarket.isETFFeeder(name) {
                kind = .fund
            } else if HoldingsMarket.isETF(code) && name.localizedCaseInsensitiveContains("ETF") {
                kind = .stock
            } else if classify.contains("fund") {
                kind = .fund
            } else {
                kind = .stock
            }

            let key = code + "-" + kind.rawValue
            guard seen.insert(key).inserted else { return nil }
            return InstrumentSuggestion(
                code: code,
                name: name,
                kind: kind,
                marketLabel: row.SecurityTypeName ?? ""
            )
        }
    }

    // MARK: Fund estimate

    private struct FundEstimatePayload: Decodable {
        let fundcode: String?
        let name: String?
        let dwjz: String?
        let gsz: String?
        let gszzl: String?
        let gztime: String?
    }

    /// 解析 `jsonpgz({"fundcode":"110011","gsz":"4.1500","gszzl":"0.24",...});`。
    static func fundEstimate(from text: String, ticker: String) -> QuoteResult? {
        guard let start = text.firstIndex(of: "("),
              let end = text.lastIndex(of: ")"),
              start < end
        else { return nil }
        let json = String(text[text.index(after: start)..<end])
        guard let data = json.data(using: .utf8),
              let payload = try? JSONDecoder().decode(FundEstimatePayload.self, from: data)
        else { return nil }

        let priceText = payload.gsz ?? payload.dwjz
        guard let priceText, let price = Double(priceText), price > 0 else { return nil }
        let previousClose = Double(payload.dwjz ?? "") ?? price
        let changePercent = Double(payload.gszzl ?? "") ?? 0

        return QuoteResult(
            ticker: ticker,
            name: payload.name ?? ticker,
            price: price,
            previousClose: previousClose,
            changePercent: changePercent,
            sparkline: [],
            updatedAt: Date()
        )
    }

    // MARK: Fund history

    private struct FundHistoryResponse: Decodable {
        struct Payload: Decodable {
            let LSJZList: [Row]?
        }
        struct Row: Decodable {
            let FSRQ: String?
            let DWJZ: String?
            let JZZZL: String?
        }
        let Data: Payload?
    }

    struct FundHistory: Equatable {
        var closes: [Double] = []
        var latestNAV: Double?
        var latestChange: Double?
    }

    /// 东财基金净值历史：列表按日期倒序，转换成从旧到新的净值序列。
    static func fundHistory(from data: Data) -> FundHistory {
        guard let response = try? JSONDecoder().decode(FundHistoryResponse.self, from: data),
              let rows = response.Data?.LSJZList
        else { return FundHistory() }

        let parsed: [(nav: Double, change: Double?)] = rows.compactMap { row in
            guard let navText = row.DWJZ, let nav = Double(navText), nav > 0 else {
                return nil
            }
            return (nav, Double(row.JZZZL ?? ""))
        }
        var history = FundHistory()
        history.closes = parsed.map(\.nav).reversed()
        history.latestNAV = parsed.first?.nav
        history.latestChange = parsed.first?.change
        return history
    }
}

// MARK: - Service

/// 免 Key 行情服务：腾讯 A股/ETF、东财 5 日 K 线、天天基金估值。
/// 不持有可变状态，可安全地在并发任务里使用。
struct QuoteService: Sendable {
    var timeout: TimeInterval = 6

    func fetchQuote(ticker: String, kind: InstrumentKind) async throws -> QuoteResult {
        let normalized = ticker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { throw QuoteError.invalidTicker }
        switch kind {
        case .stock:
            return try await fetchStockQuote(ticker: normalized)
        case .fund:
            return try await fetchFundQuote(ticker: normalized)
        }
    }

    // MARK: Stock / ETF

    private func fetchStockQuote(ticker: String) async throws -> QuoteResult {
        let symbol = MarketSymbol(ticker: ticker)
        guard let quoteURL = URL(string: "https://qt.gtimg.cn/q=\(symbol.tencentSymbol)") else {
            throw QuoteError.invalidTicker
        }

        async let quoteData = data(from: quoteURL)
        async let closes = stockCloses(symbol: symbol)
        let (payload, sparkline) = try await (quoteData, closes)

        guard let text = TextDecoding.gbkString(from: payload),
              var quote = QuoteParser.tencentQuote(from: text, ticker: ticker)
        else {
            throw QuoteError.parseFailed
        }
        quote.sparkline = sparkline
        return quote
    }

    /// 5 日收盘价：东财优先，失败回退腾讯 K 线。
    private func stockCloses(symbol: MarketSymbol) async -> [Double] {
        if let url = eastmoneyKlineURL(secID: symbol.eastmoneySecID),
           let data = try? await data(from: url, timeout: min(timeout, 2.5)) {
            let closes = QuoteParser.eastmoneyCloses(from: data)
            if closes.count >= 2 {
                return closes
            }
        }
        if let url = tencentKlineURL(symbol: symbol.tencentSymbol),
           let data = try? await data(from: url) {
            let closes = QuoteParser.tencentCloses(from: data)
            if closes.count >= 2 {
                return closes
            }
        }
        return []
    }

    // MARK: Fund

    private func fetchFundQuote(ticker: String) async throws -> QuoteResult {
        if let url = fundEstimateURL(ticker: ticker),
           let data = try? await data(from: url, headers: fundHeaders),
           let text = String(data: data, encoding: .utf8),
           var estimate = QuoteParser.fundEstimate(from: text, ticker: ticker) {
            estimate.sparkline = await fundCloses(ticker: ticker)
            return estimate
        }

        // 估值接口不可用时，用最近净值兜底。
        guard let url = fundHistoryURL(ticker: ticker) else {
            throw QuoteError.invalidTicker
        }
        let data = try await data(from: url, headers: fundHeaders)
        let history = QuoteParser.fundHistory(from: data)
        guard let nav = history.latestNAV else {
            throw QuoteError.parseFailed
        }
        let previous = history.closes.dropLast().last ?? nav
        return QuoteResult(
            ticker: ticker,
            name: ticker,
            price: nav,
            previousClose: previous,
            changePercent: history.latestChange ?? 0,
            sparkline: history.closes,
            updatedAt: Date()
        )
    }

    private func fundCloses(ticker: String) async -> [Double] {
        guard let url = fundHistoryURL(ticker: ticker),
              let data = try? await data(from: url, headers: fundHeaders)
        else { return [] }
        return QuoteParser.fundHistory(from: data).closes
    }

    // MARK: Instrument search

    /// 东财搜索建议：支持代码、名称、拼音；无结果返回空数组。
    func searchInstruments(keyword: String) async throws -> [InstrumentSuggestion] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard var components = URLComponents(
            string: "https://searchapi.eastmoney.com/api/suggest/get"
        ) else {
            throw QuoteError.invalidTicker
        }
        components.queryItems = [
            URLQueryItem(name: "input", value: trimmed),
            URLQueryItem(name: "type", value: "14"),
            URLQueryItem(name: "token", value: "D43BF722C8E33BDC906FB84D85E326E8"),
            URLQueryItem(name: "count", value: "12"),
        ]
        guard let url = components.url else { throw QuoteError.invalidTicker }
        let data = try await data(from: url, timeout: min(timeout, 4))
        return QuoteParser.eastmoneySearch(from: data)
    }

    // MARK: URLs

    private var fundHeaders: [String: String] {
        [
            "Referer": "https://fundf10.eastmoney.com/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)",
        ]
    }

    private func eastmoneyKlineURL(secID: String) -> URL? {
        var components = URLComponents(
            string: "https://push2his.eastmoney.com/api/qt/stock/kline/get"
        )
        components?.queryItems = [
            URLQueryItem(name: "secid", value: secID),
            URLQueryItem(name: "klt", value: "101"),
            URLQueryItem(name: "fqt", value: "1"),
            URLQueryItem(name: "lmt", value: "5"),
            URLQueryItem(name: "end", value: "20500101"),
            URLQueryItem(name: "fields1", value: "f1,f2,f3,f4,f5,f6"),
            URLQueryItem(
                name: "fields2",
                value: "f51,f52,f53,f54,f55,f56,f57,f58,f59,f60,f61"
            ),
        ]
        return components?.url
    }

    private func tencentKlineURL(symbol: String) -> URL? {
        URL(
            string: "https://web.ifzq.gtimg.cn/appstock/app/fqkline/get?param=\(symbol),day,,,5,qfq"
        )
    }

    private func fundEstimateURL(ticker: String) -> URL? {
        URL(string: "https://fundgz.1234567.com.cn/js/\(ticker).js")
    }

    private func fundHistoryURL(ticker: String) -> URL? {
        var components = URLComponents(
            string: "https://api.fund.eastmoney.com/f10/lsjz"
        )
        components?.queryItems = [
            URLQueryItem(name: "fundCode", value: ticker),
            URLQueryItem(name: "pageIndex", value: "1"),
            URLQueryItem(name: "pageSize", value: "5"),
            URLQueryItem(name: "startDate", value: ""),
            URLQueryItem(name: "endDate", value: ""),
        ]
        return components?.url
    }

    // MARK: Transport

    private func data(
        from url: URL,
        headers: [String: String] = [:],
        timeout: TimeInterval? = nil
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout ?? self.timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            throw QuoteError.httpStatus(http.statusCode)
        }
        return data
    }
}
