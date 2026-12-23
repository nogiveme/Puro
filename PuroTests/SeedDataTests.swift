import XCTest
import SwiftData
import CoreGraphics
@testable import Puro

/// Phase 1 冒烟测试：演示数据必须与设计稿数字完全一致。
@MainActor
final class SeedDataTests: XCTestCase {

    private var container: ModelContainer?

    private func makeSeededContext() throws -> ModelContext {
        let container = try ModelContainerFactory.makeInMemory()
        try PreviewSeeder.seed(in: container.mainContext)
        self.container = container
        return container.mainContext
    }

    func testSeededAccountsProduceDesignNetWorth() throws {
        let context = try makeSeededContext()
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let snapshots = try context.fetch(FetchDescriptor<DailySnapshot>())

        let summary = LedgerEngine.summary(accounts: accounts, snapshots: snapshots)

        XCTAssertEqual(summary.totalAssets, 455_650, accuracy: 0.5)
        XCTAssertEqual(summary.totalLiabilities, 27_000, accuracy: 0.5)
        XCTAssertEqual(summary.netWorth, 428_650, accuracy: 0.5)
        XCTAssertEqual(summary.investmentCost, 225_400, accuracy: 0.5)
        XCTAssertEqual(summary.investmentProfitLoss, 21_400, accuracy: 0.5)
        XCTAssertEqual(summary.dayChange, 1_580, accuracy: 0.5)
    }

    func testCategoryTotalsMatchDesign() throws {
        let context = try makeSeededContext()
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let totals = LedgerEngine.totals(from: accounts)

        XCTAssertEqual(totals[.investment] ?? 0, 246_800, accuracy: 0.5)
        XCTAssertEqual(totals[.liquid] ?? 0, 86_450, accuracy: 0.5)
        XCTAssertEqual(totals[.fixed] ?? 0, 110_000, accuracy: 0.5)
        XCTAssertEqual(totals[.receivable] ?? 0, 12_400, accuracy: 0.5)
        XCTAssertEqual(totals[.liability] ?? 0, 27_000, accuracy: 0.5)
    }

    func testSnapshotAnchorsMatchDesign() throws {
        let context = try makeSeededContext()
        let snapshots = try context.fetch(
            FetchDescriptor<DailySnapshot>(sortBy: [SortDescriptor(\.day)])
        )
        let latest = try XCTUnwrap(snapshots.last)
        let earliest = try XCTUnwrap(snapshots.first)
        let calendar = Calendar.current

        XCTAssertEqual(latest.netWorth, 428_650, accuracy: 0.5)
        XCTAssertEqual(earliest.netWorth, 385_800, accuracy: 0.5)
        XCTAssertEqual(latest.netWorth - earliest.netWorth, 42_850, accuracy: 0.5)

        let yesterday = try XCTUnwrap(
            calendar.date(byAdding: .day, value: -1, to: latest.day)
        )
        let yesterdaySnapshot = try XCTUnwrap(
            snapshots.first { calendar.isDate($0.day, inSameDayAs: yesterday) }
        )
        XCTAssertEqual(yesterdaySnapshot.netWorth, 427_070, accuracy: 0.5)

        let threeMonthsAgo = try XCTUnwrap(
            calendar.date(byAdding: .day, value: -90, to: latest.day)
        )
        let threeMonthSnapshot = try XCTUnwrap(
            snapshots.first { calendar.isDate($0.day, inSameDayAs: threeMonthsAgo) }
        )
        XCTAssertEqual(threeMonthSnapshot.netWorth, 394_450, accuracy: 0.5)
        XCTAssertEqual(latest.netWorth - threeMonthSnapshot.netWorth, 34_200, accuracy: 0.5)
    }

    func testEmptyLaunchDoesNotCreateRecords() throws {
        let store = try ModelContainerFactory.makeInMemory()
        let context = store.mainContext
        try LegacyDemoCleanup.run(in: context)
        try SnapshotService.backfill(context: context)
        _ = try RecurringEngine.applyDueRules(context: context)
        try SnapshotService.captureToday(context: context)
        try assertEmpty(context)
    }

    func testLegacyDemoRemovedOnceIncludingSnapshotsAndRules() throws {
        let context = try makeSeededContext()
        try SnapshotService.captureToday(context: context)
        try LegacyDemoCleanup.run(in: context)
        try LegacyDemoCleanup.run(in: context)
        try SnapshotService.captureToday(context: context)
        try assertEmpty(context)
    }

    private func assertEmpty(_ context: ModelContext) throws {
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssetAccount>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DailySnapshot>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BalanceRecord>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssetGroup>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<InvestmentAccount>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RecurringRule>()), 0)
    }

    func testCleanupKeepsUserAccountWithSameNameAndManualHistory() throws {
        let context = try makeSeededContext()
        let cash = AssetAccount(name: "现金", category: .liquid, balance: 123)
        context.insert(cash)
        let edited = try XCTUnwrap(context.fetch(FetchDescriptor<AssetAccount>()).first {
            $0.name == "家用轿车"
        })
        edited.balance = 20000
        let record = BalanceRecord(
            account: edited, delta: -2000, resultingBalance: 20000, type: .balanceUpdate
        )
        context.insert(record)
        try context.save()

        try LegacyDemoCleanup.run(in: context)
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        XCTAssertEqual(Set(accounts.map(\.id)), Set([cash.id, edited.id]))
        let history = try context.fetch(FetchDescriptor<BalanceRecord>())
        XCTAssertEqual(history.map(\.id), [record.id])
        try SnapshotService.captureToday(context: context)
        let snapshots = try context.fetch(FetchDescriptor<DailySnapshot>())
        XCTAssertEqual(snapshots.map(\.netWorth), [20123])
    }

    func testCleanupSkipsUnrelatedSnapshotWithSameWorth() throws {
        let store = try ModelContainerFactory.makeInMemory()
        let context = store.mainContext
        let snapshot = PreviewSeeder.makeSnapshot(day: Date(), netWorth: 385800)
        context.insert(snapshot)
        try context.save()
        try LegacyDemoCleanup.run(in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DailySnapshot>()), 1)
    }

    func testMoneyFormatting() {
        XCTAssertEqual(MoneyFormat.currency(428_650), "¥428,650")
        XCTAssertEqual(MoneyFormat.currency(1_580, signed: true), "+¥1,580")
        XCTAssertEqual(MoneyFormat.currency(-27_000), "-¥27,000")
        XCTAssertEqual(MoneyFormat.percent(0.37), "+0.37%")
        XCTAssertEqual(MoneyFormat.percent(8.67), "+8.7%")
        XCTAssertEqual(MoneyFormat.sharePercent(0.5417), "54%")
    }

    func testTreemapPreservesArea() {
        let values: [Double] = [246_800, 110_000, 86_450, 12_400, 27_000]
        let rect = CGRect(x: 0, y: 0, width: 300, height: 460)
        let frames = TreemapLayout.frames(values: values, in: rect)

        XCTAssertEqual(frames.count, values.count)
        let area = frames.reduce(CGFloat(0)) { $0 + $1.width * $1.height }
        XCTAssertEqual(Double(area), Double(rect.width * rect.height), accuracy: 10)
        for frame in frames {
            XCTAssertGreaterThan(frame.width, 0)
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertTrue(rect.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
    }

    func testSeededInvestmentAccounts() throws {
        let context = try makeSeededContext()
        let investmentAccounts = try context.fetch(FetchDescriptor<InvestmentAccount>())
        XCTAssertEqual(investmentAccounts.count, 3)
        XCTAssertEqual(
            Set(investmentAccounts.map(\.name)),
            ["华泰证券", "蚂蚁财富", "东方财富"]
        )

        let holdings = try context.fetch(FetchDescriptor<AssetAccount>())
            .filter { $0.category == .investment }
        XCTAssertEqual(holdings.count, 4)
        XCTAssertEqual(holdings.filter { $0.investmentAccountName == "华泰证券" }.count, 3)
        XCTAssertEqual(holdings.filter { $0.investmentAccountName == "蚂蚁财富" }.count, 1)
    }
}
