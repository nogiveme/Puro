import Foundation

enum CandlePeriod: String, CaseIterable {
    case day = "日 K", week = "周 K", month = "月 K"

    var initialCount: Int {
        switch self {
        case .day: 30
        case .week: 26
        case .month: 18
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
    private let baseline: String?
    private let breakdown: String

    // 仅在展开分类变动时解码选中柱的两份数据。
    var contributions: [String: Double]? {
        let before = baseline.map(DailySnapshot.decodeRaw) ?? [:]
        let after = DailySnapshot.decodeRaw(breakdown)
        guard !before.isEmpty, !after.isEmpty else { return nil }
        var values: [String: Double] = [:]
        for key in Set(before.keys).union(after.keys) {
            guard AssetCategory(rawValue: key) != nil || key.hasPrefix("custom:") else { continue }
            let delta = (after[key] ?? 0) - (before[key] ?? 0)
            values[key] = key == AssetCategory.liability.rawValue ? -delta : delta
        }
        return values
    }

    var change: Double? { opening.map { close - $0 } }
    var percent: Double? {
        guard let opening, opening != 0 else { return nil }
        return (close - opening) / abs(opening) * 100
    }

    // 输入由 @Query 按日期升序提供。保留全部周期，绘制时只截取可见窗口。
    static func series(_ snapshots: [DailySnapshot], period: CandlePeriod,
                       calendar: Calendar = .current) -> [Self] {
        var calendar = calendar
        calendar.firstWeekday = 2
        var result: [Self] = []
        var end = snapshots.count
        while end > 0 {
            let last = snapshots[end - 1]
            let start = calendar.dateInterval(of: period.component, for: last.day)?.start ?? last.day
            var i = end - 1
            while i > 0 && snapshots[i - 1].day >= start { i -= 1 }
            let first = snapshots[i]
            let previous = i > 0 ? snapshots[i - 1] : nil
            let opening = first.openingWorth ?? previous?.netWorth
            let baseline = first.openingBreakdownJSON ?? previous?.breakdownJSON
            var high = last.highestWorth
            var low = last.lowestWorth
            if period != .day {
                // 历史周/月线只汇总可观测的快照，包含期初基准。
                let days = snapshots[i..<end]
                high = days.reduce(opening ?? first.netWorth) { max($0, $1.highestWorth ?? $1.netWorth) }
                low = days.reduce(opening ?? first.netWorth) { min($0, $1.lowestWorth ?? $1.netWorth) }
            }
            result.append(Self(id: last.day, opening: opening, high: high, low: low,
                               close: last.netWorth, baseline: baseline, breakdown: last.breakdownJSON))
            // 旧账本中间可能有断档。仅在图中延续上次净值，不伪造日内极值或改写历史快照。
            if let previous {
                var cursor = start
                while let prior = calendar.date(byAdding: period.component, value: -1, to: cursor),
                      prior > previous.day, prior < cursor {
                    let date = calendar.date(byAdding: .day, value: -1, to: cursor) ?? prior
                    result.append(Self(id: date, opening: previous.netWorth, high: nil, low: nil,
                                       close: previous.netWorth, baseline: previous.breakdownJSON,
                                       breakdown: previous.breakdownJSON))
                    cursor = prior
                }
            }
            end = i
        }
        return result.reversed()
    }
}
