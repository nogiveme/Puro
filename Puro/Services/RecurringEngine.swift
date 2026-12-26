import Foundation
import SwiftData

/// 自动记账规则执行器：App 启动与手动触发时补记所有到期规则。
@MainActor
enum RecurringEngine {

    static let maxApplicationsPerRule = 60

    private struct Debit: Hashable {
        let account: UUID
        let day: Date
        let cents: Int64
    }

    enum ReviewChoice {
        case skip, recordSeparately
    }

    struct ReviewExpired: LocalizedError {
        var errorDescription: String? { "本期规则或关联记录已变化，请重新检查到期规则。" }
    }

    /// 返回本次实际补记的条数；同一条规则跨多月未启动会按周期逐条补记。
    @discardableResult
    static func applyDueRules(context: ModelContext, now: Date = Date()) throws -> Int {
        let rules = try context.fetch(FetchDescriptor<RecurringRule>())
        guard !rules.isEmpty else { return 0 }
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let calendar = Calendar.current
        let debits = try capturedDebits(for: rules, context: context, now: now)

        var applied = 0
        for rule in rules {
            guard let account = targetAccount(for: rule, in: accounts) else {
                if !rule.needsAccountSelection { rule.needsAccountSelection = true }
                if rule.isEnabled { rule.isEnabled = false }
                if rule.reviewDueAt != nil { rule.reviewDueAt = nil }
                continue
            }
            if rule.accountID == nil { rule.accountID = account.id }
            if rule.accountName != account.name { rule.accountName = account.name }
            guard rule.isEnabled, rule.nextRunDate <= now else { continue }

            var runs = 0
            while rule.nextRunDate <= now, runs < maxApplicationsPerRule {
                let runDate = rule.nextRunDate
                if matches(debits, rule: rule) {
                    if rule.reviewDueAt != runDate { rule.reviewDueAt = runDate }
                    break
                }
                guard let next = nextRunDate(
                    after: runDate,
                    frequency: rule.frequency,
                    calendar: calendar
                ) else { break }
                rule.reviewDueAt = nil
                apply(rule: rule, to: account, on: runDate, context: context)
                rule.nextRunDate = next
                runs += 1
                applied += 1
            }
        }

        // 快照和本次流水一起提交。没有扣款也要保存规则迁移和待核对状态。
        if applied > 0 { try SnapshotService.capture(day: now, context: context) }
        if context.hasChanges { try context.save() }
        return applied
    }

    /// 只处理点击确认的这一期。后续到期项仍按各自的发生日查重。
    static func resolve(
        rule: RecurringRule, dueAt: Date, choice: ReviewChoice,
        context: ModelContext, now: Date = Date()
    ) throws {
        guard rule.isEnabled, rule.nextRunDate == dueAt, rule.reviewDueAt == dueAt, dueAt <= now,
              let account = targetAccount(for: rule, in: try context.fetch(FetchDescriptor<AssetAccount>())),
              matches(try capturedDebits(for: [rule], context: context, now: now), rule: rule),
              let next = nextRunDate(after: dueAt, frequency: rule.frequency, calendar: .current) else {
            throw ReviewExpired()
        }
        if choice == .recordSeparately {
            apply(rule: rule, to: account, on: dueAt, context: context)
        }
        rule.nextRunDate = next
        rule.reviewDueAt = nil
        if choice == .recordSeparately { try SnapshotService.capture(day: now, context: context) }
        if context.hasChanges { try context.save() }
    }

    private static func capturedDebits(for rules: [RecurringRule], context: ModelContext, now: Date) throws -> Set<Debit> {
        let calendar = Calendar.current
        guard let first = rules.filter({ $0.isEnabled && $0.amount < 0 && $0.nextRunDate <= now })
            .map(\.nextRunDate).min() else { return [] }
        let start = calendar.startOfDay(for: first)
        let entries = try context.fetch(FetchDescriptor<CaptureEntry>(predicate: #Predicate {
            $0.occurredAt >= start && $0.voidedAt == nil
        }))
        return Set(entries.compactMap { entry in
            guard let account = entry.sourceID else { return nil }
            return Debit(account: account, day: calendar.startOfDay(for: entry.occurredAt), cents: entry.amountCents)
        })
    }

    private static func matches(_ debits: Set<Debit>, rule: RecurringRule) -> Bool {
        guard let id = rule.accountID, rule.amount < 0,
              let cents = Int64(exactly: (-rule.amount * 100).rounded()) else { return false }
        return debits.contains(Debit(account: id, day: Calendar.current.startOfDay(for: rule.nextRunDate), cents: cents))
    }

    static func nextRunDate(
        after date: Date,
        frequency: RecurringFrequency,
        calendar: Calendar
    ) -> Date? {
        switch frequency {
        case .daily: calendar.date(byAdding: .day, value: 1, to: date)
        case .weekly: calendar.date(byAdding: .day, value: 7, to: date)
        case .monthly: calendar.date(byAdding: .month, value: 1, to: date)
        case .yearly: calendar.date(byAdding: .year, value: 1, to: date)
        }
    }

    static func targetAccount(for rule: RecurringRule, in accounts: [AssetAccount]) -> AssetAccount? {
        guard !rule.needsAccountSelection, let category = AssetCategory(rawValue: rule.categoryRaw),
              !category.isLiability, category != .receivable else { return nil }
        let candidates = accounts.filter { account in
            if let id = rule.accountID { return account.id == id }
            return !rule.accountName.isEmpty && account.name == rule.accountName && account.categoryRaw == rule.categoryRaw
        }
        guard candidates.count == 1, let account = candidates.first, !account.isArchived,
              account.customCategoryID == nil, account.categoryRaw == rule.categoryRaw else { return nil }
        return account
    }

    private static func apply(
        rule: RecurringRule,
        to account: AssetAccount,
        on date: Date,
        context: ModelContext
    ) {
        let delta = rule.amount
        account.balance += delta
        account.updatedAt = date
        context.insert(
            BalanceRecord(
                account: account,
                delta: delta,
                resultingBalance: account.balance,
                type: .recurring,
                note: rule.title,
                date: date
            )
        )
    }
}
