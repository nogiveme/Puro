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

    func testLegacyBindingSurvivesRenameAndRejectsArchivedReplacement() throws {
        let context = try makeContext()
        let day = Date()
        let card = AssetAccount(name: "工资卡", category: .liquid, balance: 100)
        let rule = RecurringRule(
            title: "订阅", amount: -5, frequency: .daily, nextRunDate: day, accountName: card.name
        )
        context.insert(card)
        context.insert(rule)
        try context.save()
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: day), 1)
        XCTAssertEqual(rule.accountID, card.id)

        let other = AssetAccount(name: card.name, category: .liquid, balance: 100)
        context.insert(other)
        card.name = "常用卡"
        try context.save()
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: rule.nextRunDate), 1)
        XCTAssertEqual(card.balance, 90)
        XCTAssertEqual(rule.accountName, "常用卡")

        card.isArchived = true
        other.name = "常用卡"
        try context.save()
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: rule.nextRunDate), 0)
        XCTAssertFalse(rule.isEnabled)
        XCTAssertEqual(other.balance, 100)
    }

    func testAmbiguousUnnamedOrWrongCategoryRulesNeverFallBack() throws {
        let context = try makeContext()
        let now = Date()
        let first = AssetAccount(name: "同名", category: .liquid, balance: 100)
        let second = AssetAccount(name: "同名", category: .liquid, balance: 100)
        let wrong = AssetAccount(name: "错类", category: .liability, balance: 100)
        for account in [first, second, wrong] { context.insert(account) }
        let rules = ["同名", "错类", "", "未找到"].map {
            RecurringRule(title: "待关联", amount: -1, nextRunDate: now, accountName: $0)
        }
        for rule in rules { context.insert(rule) }
        try context.save()
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: now), 0)
        XCTAssertTrue(rules.allSatisfy { $0.accountID == nil && $0.needsAccountSelection && !$0.isEnabled })
        second.name = "未找到"
        try context.save()
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: now), 0)
        XCTAssertTrue(rules.allSatisfy { $0.accountID == nil })
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BalanceRecord>()), 0)
    }

    func testCapturedPaymentRequiresDecisionOnlyForSameDayAccountAndAmount() throws {
        let context = try makeContext()
        let now = Date()
        let card = AssetAccount(name: "已扣卡", category: .liquid, balance: 982)
        let other = AssetAccount(name: "其他卡", category: .liquid, balance: 100)
        let saved = CaptureEntry(id: UUID(), at: now)
        saved.amountCents = 1800
        saved.sourceID = card.id
        let rule = RecurringRule(title: "订阅", amount: -18, nextRunDate: now, accountID: card.id)
        let otherRule = RecurringRule(title: "另一个订阅", amount: -18, nextRunDate: now, accountID: other.id)
        context.insert(card)
        context.insert(other)
        context.insert(saved)
        context.insert(rule)
        context.insert(otherRule)
        try context.save()
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: now), 1)
        XCTAssertEqual(other.balance, 82)
        XCTAssertEqual(card.balance, 982)
        XCTAssertEqual(rule.nextRunDate, now)
        XCTAssertEqual(rule.reviewDueAt, now)
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: now), 0)
        try RecurringEngine.resolve(rule: rule, dueAt: now, choice: .skip, context: context, now: now)
        XCTAssertNil(rule.reviewDueAt)
        XCTAssertGreaterThan(rule.nextRunDate, now)
        XCTAssertEqual(card.balance, 982)
        XCTAssertThrowsError(try RecurringEngine.resolve(
            rule: rule, dueAt: now, choice: .recordSeparately, context: context, now: now
        ))
    }

    func testDistinctPaymentCanBeRecordedAfterReviewAndVoidedPaymentDoesNotBlock() throws {
        let context = try makeContext()
        let now = Date()
        let card = AssetAccount(name: "储蓄卡", category: .liquid, balance: 82)
        let saved = CaptureEntry(id: UUID(), at: now)
        saved.amountCents = 1800
        saved.sourceID = card.id
        let rule = RecurringRule(title: "付款", amount: -18, frequency: .daily, nextRunDate: now, accountID: card.id)
        context.insert(card)
        context.insert(saved)
        context.insert(rule)
        try context.save()
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: now), 0)
        try RecurringEngine.resolve(rule: rule, dueAt: now, choice: .recordSeparately, context: context, now: now)
        XCTAssertEqual(card.balance, 64)
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: now), 0)
        let voided = CaptureEntry(id: UUID(), at: rule.nextRunDate)
        voided.sourceID = card.id
        voided.amountCents = 1800
        voided.voidedAt = rule.nextRunDate
        context.insert(voided)
        try context.save()
        XCTAssertEqual(try RecurringEngine.applyDueRules(context: context, now: rule.nextRunDate), 1)
        XCTAssertEqual(card.balance, 46)
    }
}
