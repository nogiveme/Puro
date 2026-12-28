import XCTest
import SwiftData
import CoreGraphics
@testable import Puro

/// 验证空账本启动和旧版演示数据清理。
@MainActor
final class SeedDataTests: XCTestCase {

    private var container: ModelContainer?

    private func makeSeededContext() throws -> ModelContext {
        let container = try ModelContainerFactory.makeInMemory()
        try PreviewSeeder.seed(in: container.mainContext)
        self.container = container
        return container.mainContext
    }

    func testEmptyLaunchDoesNotCreateRecords() throws {
        let store = try ModelContainerFactory.makeInMemory()
        let context = store.mainContext
        try LegacyDemoCleanup.run(in: context)
        try AssetOrganization.migrate(in: context)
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

    func testCleanupKeepsBrokerUsedByUserHolding() throws {
        let context = try makeSeededContext()
        let broker = try XCTUnwrap(context.fetch(FetchDescriptor<InvestmentAccount>()).first)
        let holding = AssetAccount(name: "自选基金", category: .investment, balance: 100,
                                   investmentAccountName: broker.name)
        context.insert(holding)
        try context.save()

        try LegacyDemoCleanup.run(in: context)
        try AssetOrganization.migrate(in: context)

        let brokers = try context.fetch(FetchDescriptor<InvestmentAccount>())
        XCTAssertEqual(brokers.map(\.id), [broker.id])
        XCTAssertEqual(holding.investmentAccountID, broker.id)
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        XCTAssertEqual(accounts.map(\.id), [holding.id])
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
}
