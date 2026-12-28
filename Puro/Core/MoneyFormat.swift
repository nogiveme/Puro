import Foundation

enum AppCurrency: String, CaseIterable, Identifiable, Sendable {
    case cny = "CNY", usd = "USD", hkd = "HKD", eur = "EUR"
    case jpy = "JPY", gbp = "GBP", sgd = "SGD", aud = "AUD"
    case cad = "CAD", krw = "KRW", chf = "CHF", twd = "TWD"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cny: "人民币"
        case .usd: "美元"
        case .hkd: "港币"
        case .eur: "欧元"
        case .jpy: "日元"
        case .gbp: "英镑"
        case .sgd: "新加坡元"
        case .aud: "澳元"
        case .cad: "加元"
        case .krw: "韩元"
        case .chf: "瑞士法郎"
        case .twd: "新台币"
        }
    }

    var symbol: String {
        switch self {
        case .cny: "¥"
        case .usd: "$"
        case .hkd: "HK$"
        case .eur: "€"
        case .jpy: "JP¥"
        case .gbp: "£"
        case .sgd: "S$"
        case .aud: "A$"
        case .cad: "C$"
        case .krw: "₩"
        case .chf: "CHF\u{00a0}"
        case .twd: "NT$"
        }
    }

    var flagAssetName: String {
        switch self {
        case .cny: "CurrencyFlagCN"
        case .usd: "CurrencyFlagUS"
        case .hkd: "CurrencyFlagHK"
        case .eur: "CurrencyFlagEU"
        case .jpy: "CurrencyFlagJP"
        case .gbp: "CurrencyFlagGB"
        case .sgd: "CurrencyFlagSG"
        case .aud: "CurrencyFlagAU"
        case .cad: "CurrencyFlagCA"
        case .krw: "CurrencyFlagKR"
        case .chf: "CurrencyFlagCH"
        case .twd: "CurrencyFlagTW"
        }
    }
}

/// 仅换算显示金额。账本、快照、行情和 CSV 始终使用人民币。
struct DisplayCurrency: Equatable, Sendable {
    let currency: AppCurrency
    private let rate: Double

    init(_ preferred: AppCurrency, rate: Double? = nil) {
        if preferred != .cny, let rate, rate.isFinite, rate > 0 {
            currency = preferred
            self.rate = rate
        } else {
            currency = .cny
            self.rate = 1
        }
    }

    /// 外币模式下明确标注人民币输入单位。
    var inputPrefix: String {
        currency == .cny ? AppCurrency.cny.symbol : AppCurrency.cny.rawValue
    }

    func amount(_ cny: Double) -> Double {
        cny * rate
    }

    func formatted(_ cny: Double, signed: Bool = false, decimals: Bool? = nil) -> String {
        let value = amount(cny)
        let showDecimals = decimals ?? (
            currency != .jpy && currency != .krw && MoneyFormat.hasFraction(value)
        )
        return MoneyFormat.currency(value, signed: signed, decimals: showDecimals, symbol: currency.symbol)
    }

    func unitPrice(_ cny: Double, isFund: Bool) -> String {
        if isFund {
            return currency.symbol + String(format: "%.4f", amount(cny))
        }
        return formatted(cny, decimals: true)
    }

    func change(_ cny: Double, percent: Double) -> String {
        "\(formatted(cny, signed: true)) (\(MoneyFormat.percent(percent)))"
    }
}

/// 全部金额与百分比格式化入口。
enum MoneyFormat {

    static func hasFraction(_ value: Double) -> Bool {
        abs(value.rounded() - value) > 0.004
    }

    static func grouped(_ value: Double, decimals: Bool = false) -> String {
        value.formatted(
            .number.locale(Locale(identifier: "zh_CN"))
                .grouping(.automatic)
                .precision(.fractionLength(decimals ? 2 : 0))
        )
    }

    /// ¥428,650 / +¥1,580 / -¥27,000
    static func currency(
        _ value: Double,
        signed: Bool = false,
        decimals: Bool = false,
        symbol: String = AppCurrency.cny.symbol
    ) -> String {
        let magnitude = grouped(abs(value), decimals: decimals)
        let sign: String
        if value < 0 {
            sign = "-"
        } else if signed {
            sign = "+"
        } else {
            sign = ""
        }
        return "\(sign)\(symbol)\(magnitude)"
    }

    /// 持仓预览和详情使用相同精度，成本缺失时不显示为持平。
    static func holdingReturn(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%+.2f%%", value)
    }

    /// +0.37% / -0.38% / +8.7%
    static func percent(_ value: Double, signed: Bool = true) -> String {
        let decimals = abs(value) < 1 ? 2 : 1
        let format = signed ? "%+.\(decimals)f%%" : "%.\(decimals)f%%"
        return String(format: format, value)
    }

    /// 54%
    static func sharePercent(_ fraction: Double) -> String {
        let value = (fraction * 100).rounded()
        return "\(Int(value))%"
    }

    /// 12月10日
    static func monthDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter.string(from: date)
    }

    /// 12月（图表 X 轴）
    static func monthLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月"
        return formatter.string(from: date)
    }

    /// 2026年12月
    static func monthTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月"
        return formatter.string(from: date)
    }

    /// 表单里可编辑的纯数字文本（不带千分位）。
    static func editableNumber(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.0001 {
            return String(Int64(value.rounded()))
        }
        return String(format: "%.2f", value)
    }
}
