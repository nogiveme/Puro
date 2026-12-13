import XCTest
import SwiftData
@testable import Puro

/// Phase 2：自动记账规则的到期补记与周期推进。
@MainActor
final class RecurringEngineTests: XCTestCase {

    private var container: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.makeInMemory()
        self.container = container
        return container.mainContext
    }

    func testAppliesDueRuleAndAdvancesNextRunDate() throws {
        let context = try makeContext()
        let now = Date()
        let account = AssetAccount(name: "工资卡", category: .liquid, balance: 1_000)
        context.insert(account)
        let rule = RecurringRule(
            title: "工资入账",
            amount: 500,
            category: .liquid,
            frequency: .monthly,
            nextRunDate: now,
            accountName: "工资卡"
        )
        context.insert(rule)
        try context.save()

        let applied = try RecurringEngine.applyDueRules(context: context, now: now)

        XCTAssertEqual(applied, 1)
        XCTAssertEqual(account.balance, 1_500, accuracy: 0.001)
        XCTAssertGreaterThan(rule.nextRunDate, now)

        let records = try context.fetch(FetchDescriptor<BalanceRecord>())
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.recordType, .recurring)
        XCTAssertEqual(records.first?.delta ?? 0, 500, accuracy: 0.001)
        XCTAssertEqual(records.first?.note, "工资入账")
    }

    func testDisabledAndFutureRulesAreSkipped() throws {
        let context = try makeContext()
        let now = Date()
        let account = AssetAccount(name: "现金", category: .liquid, balance: 1_000)
        context.insert(account)
        context.insert(
            RecurringRule(
                title: "已停用",
                amount: -50,
                category: .liquid,
                frequency: .monthly,
                isEnabled: false,
                nextRunDate: now.addingTimeInterval(-86_400),
                accountName: "现金"
            )
        )
        context.insert(
            RecurringRule(
                title: "未来",
                amount: 50,
                category: .liquid,
                frequency: .monthly,
                nextRunDate: now.addingTimeInterval(86_400 * 5),
                accountName: "现金"
            )
        )
        try context.save()

        let applied = try RecurringEngine.applyDueRules(context: context, now: now)

        XCTAssertEqual(applied, 0)
        XCTAssertEqual(account.balance, 1_000, accuracy: 0.001)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BalanceRecord>()), 0)
    }

    func testMissedPeriodsAreBackfilled() throws {
        let context = try makeContext()
        let now = Date()
        let calendar = Calendar.current
        let account = AssetAccount(name: "现金", category: .liquid, balance: 0)
        context.insert(account)
        let firstRun = try XCTUnwrap(calendar.date(byAdding: .day, value: -45, to: now))
        let rule = RecurringRule(
            title: "订阅",
            amount: -100,
            category: .liquid,
            frequency: .monthly,
            nextRunDate: firstRun,
            accountName: "现金"
        )
        context.insert(rule)
        try context.save()

        let applied = try RecurringEngine.applyDueRules(context: context, now: now)

        XCTAssertEqual(applied, 2)
        XCTAssertEqual(account.balance, -200, accuracy: 0.001)
        XCTAssertGreaterThan(rule.nextRunDate, now)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BalanceRecord>()), 2)
    }

    func testRuleWithoutMatchingAccountIsSkipped() throws {
        let context = try makeContext()
        let now = Date()
        let rule = RecurringRule(
            title: "无账户",
            amount: 100,
            category: .liquid,
            frequency: .monthly,
            nextRunDate: now,
            accountName: "不存在的卡"
        )
        context.insert(rule)
        try context.save()

        let applied = try RecurringEngine.applyDueRules(context: context, now: now)

        XCTAssertEqual(applied, 0)
        XCTAssertLessThanOrEqual(rule.nextRunDate, now)
    }

    func testRecurringApplicationWritesSnapshot() throws {
        let context = try makeContext()
        let now = Date()
        let account = AssetAccount(name: "现金", category: .liquid, balance: 1_000)
        context.insert(account)
        context.insert(
            RecurringRule(
                title: "利息",
                amount: 20,
                category: .liquid,
                frequency: .daily,
                nextRunDate: now.addingTimeInterval(-86_400),
                accountName: "现金"
            )
        )
        try context.save()

        let applied = try RecurringEngine.applyDueRules(context: context, now: now)
        XCTAssertGreaterThanOrEqual(applied, 1)

        let snapshots = try context.fetch(FetchDescriptor<DailySnapshot>())
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(try XCTUnwrap(snapshots.first).netWorth, account.balance, accuracy: 0.5)
    }
}
