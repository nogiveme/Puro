import Foundation

/// 只自动估值已支持的沪深人民币股票及场内 ETF，其他市场保留为草稿。
enum HoldingsMarket {
    // 联接基金持有 ETF，本身按场外基金净值估价。
    static func isETFFeeder(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("ETF") && name.contains("联接")
    }

    static func isETF(_ ticker: String) -> Bool {
        ticker.count == 6 && ticker.allSatisfy { $0.isASCII && $0.isNumber }
            && ["51", "52", "56", "58", "159"].contains(where: { ticker.hasPrefix($0) })
    }

    static func supports(_ ticker: String) -> Bool {
        ticker.count == 6 && ticker.allSatisfy { $0.isASCII && $0.isNumber }
            && (isETF(ticker) || ["600","601","603","605","688","000","001","002","003","300","301"]
                .contains(where: { ticker.hasPrefix($0) }))
    }
}

struct HoldingsIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum HoldingsNumber {
    static func text(_ value: Decimal?) -> String {
        value.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
    }

    static func parse(_ raw: String) throws -> Decimal? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard value.range(of: #"^[0-9]{1,12}(\.[0-9]{1,8})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) else {
            throw HoldingsIssue("请填写非负数字，金额以元为单位，不使用逗号或万元。")
        }
        return amount
    }

    static func amount(_ raw: String) throws -> Double? {
        guard let value = try parse(raw) else { return nil }
        guard round(value) == value else { throw HoldingsIssue("人民币金额最多保留两位小数。") }
        return try money(value)
    }

    static func round(_ value: Decimal) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, 2, .plain)
        return output
    }

    static func money(_ value: Decimal) throws -> Double {
        let rounded = round(value)
        let result = NSDecimalNumber(decimal: rounded).doubleValue
        guard result >= 0, result < 1e12, round(Decimal(result)) == rounded else {
            throw HoldingsIssue("金额超出可准确记账的范围。")
        }
        return result
    }
}

struct HoldingInput: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var ticker: String
    var shares: String
    var value: String
    var price: String
    var costPrice: String
    var totalCost = ""
    var warning: String
    var page: Int

    init(_ row: ScannedHolding = ScannedHolding(), page: Int = 1) {
        self.name = row.name
        self.ticker = row.ticker
        self.shares = HoldingsNumber.text(row.shares)
        self.value = HoldingsNumber.text(row.marketValue)
        self.price = HoldingsNumber.text(row.price)
        self.costPrice = HoldingsNumber.text(row.costPrice)
        self.warning = row.warning
        self.page = page
    }

    struct Values {
        var shares: Double
        var value: Double
        var cost: Double?
    }

    func validated() throws -> Values {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw HoldingsIssue("请补充证券名称。")
        }
        guard !HoldingsMarket.isETFFeeder(name) else {
            throw HoldingsIssue("\(name) · 场外联接基金请在投资理财中通过「新增持仓」添加。")
        }
        guard HoldingsMarket.supports(ticker) else {
            throw HoldingsIssue("\(name) · 请核对六位代码，仅支持沪深 A 股和场内 ETF。")
        }
        guard let quantity = try HoldingsNumber.parse(shares), quantity > 0,
              quantity == Decimal(NSDecimalNumber(decimal: quantity).int64Value) else {
            throw HoldingsIssue("\(name) · 请填实际持有股数或份数，清仓需单独核对。")
        }
        let unitPrice = try HoldingsNumber.parse(price)
        let cost = try HoldingsNumber.parse(costPrice)
        let explicitValue = try HoldingsNumber.amount(value)
        let explicitCost = try HoldingsNumber.amount(totalCost)
        if let unitPrice, let explicitValue {
            let digits = price.split(separator: ".").dropFirst().first?.count ?? 0
            let tolerance = Decimal(sign: .plus, exponent: -max(digits, 2), significand: quantity) / 2
            guard abs(unitPrice * quantity - Decimal(explicitValue)) <= tolerance + Decimal(5) / 1000 else {
                throw HoldingsIssue("\(name) · 持仓乘现价与市值不符，请修正或清空不可靠的现价。")
            }
        }
        let market = try explicitValue ?? HoldingsNumber.money((unitPrice ?? 0) * quantity)
        guard market > 0 else { throw HoldingsIssue("\(name) · 请补充市值或现价。") }
        let basis = try explicitCost ?? cost.map { try HoldingsNumber.money($0 * quantity) }
        return Values(shares: NSDecimalNumber(decimal: quantity).doubleValue, value: market, cost: basis)
    }
}

struct HoldingsInput {
    enum Destination: Hashable {
        case unselected, existing(UUID), create, unassigned
    }
    enum Cash: Hashable {
        case unselected, none, create, existing(UUID), split(UUID)
    }

    var requestID = UUID()
    var brokerID = UUID()
    var cashID = UUID()
    var sourceIDs: [UUID]
    var fingerprints: [String]
    var destination = Destination.unselected
    var brokerName = ""
    var cash = Cash.unselected
    var redundantTotalID: UUID?
    var bankID: UUID?
    var transfer = ""
    var observedAt: Date
    var rows: [HoldingInput] = []
    var securities: String
    var money: String
    var total: String
    var warnings: [String] = []
    var overlapCount = 0

    init(drafts: [CaptureDraft]) {
        let scans = drafts.compactMap(\.portfolio)
        sourceIDs = drafts.map(\.id)
        fingerprints = drafts.map(\.fingerprint).filter { !$0.isEmpty }
        observedAt = drafts.map(\.createdAt).max() ?? Date()
        securities = HoldingsNumber.text(scans.compactMap(\.securitiesValue).first)
        money = HoldingsNumber.text(scans.compactMap(\.cash).first)
        total = HoldingsNumber.text(scans.compactMap(\.total).first)
        var seen: [ScannedHolding] = []
        for (i, scan) in scans.enumerated() {
            if !scan.warning.isEmpty { warnings.append("第 \(i + 1) 屏 · \(scan.warning)") }
            for row in scan.holdings {
                if !row.ticker.isEmpty, seen.contains(where: {
                    $0.ticker == row.ticker && $0.name == row.name && $0.shares == row.shares
                    && $0.price == row.price && $0.marketValue == row.marketValue && $0.costPrice == row.costPrice
                }) {
                    overlapCount += 1
                    continue
                }
                seen.append(row)
                rows.append(HoldingInput(row, page: i + 1))
            }
        }
        for (title, values) in [("证券市值", scans.compactMap(\.securitiesValue)),
                                ("资金余额", scans.compactMap(\.cash)), ("总资产", scans.compactMap(\.total))] {
            if Set(values).count > 1 {
                warnings.append("\(title)跨屏不一致，请核实是否同一账户、同一时点，并更正合计：" +
                                values.map { HoldingsNumber.text($0) }.joined(separator: " / "))
            }
        }
    }
}
