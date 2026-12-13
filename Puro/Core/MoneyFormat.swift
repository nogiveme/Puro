import Foundation

/// 全部金额与百分比格式化入口。
///
/// 每次调用都创建局部 `NumberFormatter`，避免 Swift 6 下全局可变状态的并发告警。
enum MoneyFormat {

    static func hasFraction(_ value: Double) -> Bool {
        abs(value.rounded() - value) > 0.004
    }

    static func grouped(_ value: Double, decimals: Bool = false) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.decimalSeparator = "."
        formatter.maximumFractionDigits = decimals ? 2 : 0
        formatter.minimumFractionDigits = decimals ? 2 : 0
        return formatter.string(from: NSNumber(value: value)) ?? "0"
    }

    /// ¥428,650 / +¥1,580 / -¥27,000
    static func currency(_ value: Double, signed: Bool = false, decimals: Bool = false) -> String {
        let magnitude = grouped(abs(value), decimals: decimals)
        let sign: String
        if value < 0 {
            sign = "-"
        } else if signed {
            sign = "+"
        } else {
            sign = ""
        }
        return "\(sign)¥\(magnitude)"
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
