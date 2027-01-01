import Foundation
import SwiftData

/// 每日净值快照：同日重复写入时原地更新，保持一天一条。
@MainActor
enum SnapshotService {

    static func capture(day: Date, context: ModelContext) throws {
        let calendar = Calendar.current
        let normalized = calendar.startOfDay(for: day)

        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let totals = LedgerEngine.categoryBalances(from: accounts)
        let assets = totals.reduce(0.0) { $1.key == AssetCategory.liability.rawValue ? $0 : $0 + $1.value }
        let liabilities = totals[AssetCategory.liability.rawValue] ?? 0

        let descriptor = FetchDescriptor<DailySnapshot>(
            sortBy: [SortDescriptor(\.day, order: .reverse)]
        )
        let snapshots = try context.fetch(descriptor)

        guard !accounts.isEmpty || !snapshots.isEmpty else { return }

        let close = assets - liabilities
        let previous = snapshots.first { $0.day < normalized }
        let existing = snapshots.first { calendar.isDate($0.day, inSameDayAs: normalized) }
        let snapshot = existing ?? DailySnapshot(day: normalized, netWorth: close,
                                                 totalAssets: assets, totalLiabilities: liabilities)
        let unknown = snapshot.rawBreakdown.filter {
            AssetCategory(rawValue: $0.key) == nil && !$0.key.hasPrefix("custom:")
        }
        let breakdown = DailySnapshot.encodeRaw(unknown.merging(totals) { _, value in value })

        // 先保存基准和已观测的值，再覆盖收盘快照。无前日数据时以首次观测为基准。
        let opening = snapshot.openingWorth ?? previous?.netWorth ?? snapshot.netWorth
        snapshot.openingWorth = opening
        if snapshot.openingBreakdownJSON == nil {
            snapshot.openingBreakdownJSON = previous?.breakdownJSON ?? existing?.breakdownJSON ?? breakdown
        }
        snapshot.highestWorth = max(snapshot.highestWorth ?? snapshot.netWorth, opening, close)
        snapshot.lowestWorth = min(snapshot.lowestWorth ?? snapshot.netWorth, opening, close)
        snapshot.netWorth = close
        snapshot.totalAssets = assets
        snapshot.totalLiabilities = liabilities
        snapshot.breakdownJSON = breakdown
        if existing == nil { context.insert(snapshot) }
        try context.save()
    }

    static func captureToday(context: ModelContext) throws {
        try capture(day: Date(), context: context)
    }

    /// 补到目标日期的前一天。目标日由 capture 写入实际余额。
    static func backfill(context: ModelContext, until date: Date = Date()) throws {
        let calendar = Calendar.current
        var descriptor = FetchDescriptor<DailySnapshot>(
            sortBy: [SortDescriptor(\.day, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let latest = try context.fetch(descriptor).first else { return }

        let today = calendar.startOfDay(for: date)
        var cursor = latest.day
        var inserted = 0
        while cursor < today {
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
            if calendar.isDate(cursor, inSameDayAs: today) { break }
            let snapshot = DailySnapshot(day: cursor, netWorth: latest.netWorth, totalAssets: latest.totalAssets,
                                         totalLiabilities: latest.totalLiabilities)
            snapshot.breakdownJSON = latest.breakdownJSON
            context.insert(snapshot)
            inserted += 1
            if inserted > 400 { break }
        }
        if inserted > 0 {
            try context.save()
        }
    }

    /// 回到前台和跨午夜可能连续触发。同一天不重复写入或覆盖日内极值。
    static func refreshDay(context: ModelContext, now: Date = Date()) throws {
        guard let day = Calendar.current.dateInterval(of: .day, for: now) else { return }
        let start = day.start
        let end = day.end
        var request = FetchDescriptor<DailySnapshot>(predicate: #Predicate { $0.day >= start && $0.day < end })
        request.fetchLimit = 1
        guard try context.fetch(request).isEmpty else { return }
        try backfill(context: context, until: now)
        try capture(day: now, context: context)
    }
}
