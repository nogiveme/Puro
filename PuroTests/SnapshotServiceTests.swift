import XCTest
import SwiftData
@testable import Puro

/// Phase 2：每日快照写入、断档补全与区间筛选。
@MainActor
final class SnapshotServiceTests: XCTestCase {

    private var container: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.makeInMemory()
        self.container = container
        return container.mainContext
    }

    func testCaptureIsIdempotentPerDay() throws {
        let context = try makeContext()
        let account = AssetAccount(name: "现金", category: .liquid, balance: 1_000)
        context.insert(account)
        try context.save()

        try SnapshotService.captureToday(context: context)
        account.balance = 1_200
        try context.save()
        try SnapshotService.captureToday(context: context)

        let snapshots = try context.fetch(FetchDescriptor<DailySnapshot>())
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(try XCTUnwrap(snapshots.first).netWorth, 1_200, accuracy: 0.5)
    }

    func testCaptureComputesNetWorthAndBreakdown() throws {
        let context = try makeContext()
        context.insert(AssetAccount(name: "现金", category: .liquid, balance: 1_000))
        context.insert(AssetAccount(name: "信用卡", category: .liability, balance: 300))
        context.insert(AssetAccount(name: "茅台", category: .investment, balance: 2_000))
        try context.save()

        try SnapshotService.captureToday(context: context)

        let snapshot = try XCTUnwrap(
            try context.fetch(FetchDescriptor<DailySnapshot>()).first
        )
        XCTAssertEqual(snapshot.totalAssets, 3_000, accuracy: 0.5)
        XCTAssertEqual(snapshot.totalLiabilities, 300, accuracy: 0.5)
        XCTAssertEqual(snapshot.netWorth, 2_700, accuracy: 0.5)
        XCTAssertEqual(snapshot.breakdown[.liquid] ?? 0, 1_000, accuracy: 0.5)
        XCTAssertEqual(snapshot.breakdown[.investment] ?? 0, 2_000, accuracy: 0.5)
        XCTAssertEqual(snapshot.breakdown[.liability] ?? 0, 300, accuracy: 0.5)
    }

    func testBackfillFillsMissingDaysUntilToday() throws {
        let context = try makeContext()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let threeDaysAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -3, to: today))
        context.insert(
            DailySnapshot(
                day: threeDaysAgo,
                netWorth: 1_000,
                totalAssets: 1_000,
                totalLiabilities: 0
            )
        )
        try context.save()

        try SnapshotService.backfill(context: context)

        let snapshots = try context.fetch(
            FetchDescriptor<DailySnapshot>(sortBy: [SortDescriptor(\.day)])
        )
        XCTAssertEqual(snapshots.count, 3) // 3 天前 + 补全的 2 天前、1 天前
        XCTAssertEqual(try XCTUnwrap(snapshots.first).netWorth, 1_000, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(snapshots.last).netWorth, 1_000, accuracy: 0.5)
        XCTAssertFalse(snapshots.contains { calendar.isDate($0.day, inSameDayAs: today) })
    }

    func testBackfillIsNoOpWhenTodayExists() throws {
        let context = try makeContext()
        context.insert(AssetAccount(name: "现金", category: .liquid, balance: 100))
        try context.save()
        try SnapshotService.captureToday(context: context)
        let before = try context.fetchCount(FetchDescriptor<DailySnapshot>())

        try SnapshotService.backfill(context: context)

        let after = try context.fetchCount(FetchDescriptor<DailySnapshot>())
        XCTAssertEqual(after, before)
    }

    func testRangeFilterUsesLatestDayAsAnchor() throws {
        let context = try makeContext()
        let calendar = Calendar.current
        let latest = calendar.startOfDay(for: Date())
        for offset in [0, 10, 40, 100] {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: latest) else {
                continue
            }
            context.insert(
                DailySnapshot(
                    day: day,
                    netWorth: 100,
                    totalAssets: 100,
                    totalLiabilities: 0
                )
            )
        }
        try context.save()

        let all = try context.fetch(FetchDescriptor<DailySnapshot>())
        XCTAssertEqual(SnapshotService.snapshots(for: .month1, in: all).count, 2)
        XCTAssertEqual(SnapshotService.snapshots(for: .month3, in: all).count, 3)
        XCTAssertEqual(SnapshotService.snapshots(for: .all, in: all).count, 4)
    }
}
