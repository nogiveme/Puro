import Foundation

enum CandlePeriod: String, CaseIterable {
    case day = "日 K", week = "周 K", month = "月 K"

    var title: String {
        switch self {
        case .day: "当日净资产变动"
        case .week: "该周净资产变动"
        case .month: "该月净资产变动"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}

struct NetWorthCandle: Identifiable {
    let id: Date
    let opening: Double?
    let high: Double?
    let low: Double?
    let close: Double
    let contributions: [String: Double]?

    var change: Double? { opening.map { close - $0 } }
    var percent: Double? {
        guard let opening, opening != 0 else { return nil }
        return (close - opening) / abs(opening) * 100
    }

    // 输入由 @Query 按日期升序提供。只解码可见区间首尾的分类数据。
    static func series(_ snapshots: [DailySnapshot], period: CandlePeriod,
                       calendar: Calendar = .current) -> [Self] {
        var calendar = calendar
        calendar.firstWeekday = 2
        var result: [Self] = []
        var end = snapshots.count
        while end > 0 && result.count < 24 {
            let last = snapshots[end - 1]
            let start = calendar.dateInterval(of: period.component, for: last.day)?.start ?? last.day
            var i = end - 1
            while i > 0 && snapshots[i - 1].day >= start { i -= 1 }
            let first = snapshots[i]
            let previous = i > 0 ? snapshots[i - 1] : nil
            let opening = first.openingWorth ?? previous?.netWorth
            let baseline = first.openingBreakdownJSON ?? previous?.breakdownJSON
            let before = baseline.map(DailySnapshot.decodeRaw) ?? [:]
            let after = last.rawBreakdown
            var changes: [String: Double]?
            if !before.isEmpty && !after.isEmpty {
                var values: [String: Double] = [:]
                for key in Set(before.keys).union(after.keys) {
                    guard AssetCategory(rawValue: key) != nil || key.hasPrefix("custom:") else { continue }
                    let delta = (after[key] ?? 0) - (before[key] ?? 0)
                    values[key] = key == AssetCategory.liability.rawValue ? -delta : delta
                }
                changes = values
            }
            var high = last.highestWorth
            var low = last.lowestWorth
            if period != .day {
                // 历史周/月线只汇总可观测的快照，包含期初基准。
                let days = snapshots[i..<end]
                high = days.reduce(opening ?? first.netWorth) { max($0, $1.highestWorth ?? $1.netWorth) }
                low = days.reduce(opening ?? first.netWorth) { min($0, $1.lowestWorth ?? $1.netWorth) }
            }
            result.append(Self(id: last.day, opening: opening, high: high, low: low,
                               close: last.netWorth, contributions: changes))
            end = i
        }
        return result.reversed()
    }
}
