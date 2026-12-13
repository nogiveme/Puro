import Foundation
import SwiftData

/// 自动记账规则执行器：App 启动与手动触发时补记所有到期规则。
@MainActor
enum RecurringEngine {

    static let maxApplicationsPerRule = 60

    /// 返回本次实际补记的条数；同一条规则跨多月未启动会按周期逐条补记。
    @discardableResult
    static func applyDueRules(context: ModelContext, now: Date = Date()) throws -> Int {
        let rules = try context.fetch(FetchDescriptor<RecurringRule>())
        guard !rules.isEmpty else { return 0 }
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let calendar = Calendar.current

        var applied = 0
        for rule in rules where rule.isEnabled {
            guard rule.category != .liability else { continue }
            guard rule.nextRunDate <= now else { continue }
            guard let account = targetAccount(for: rule, in: accounts) else { continue }

            var runs = 0
            while rule.nextRunDate <= now, runs < maxApplicationsPerRule {
                let runDate = rule.nextRunDate
                apply(rule: rule, to: account, on: runDate, context: context)
                guard let next = nextRunDate(
                    after: runDate,
                    frequency: rule.frequency,
                    calendar: calendar
                ) else { break }
                rule.nextRunDate = next
                runs += 1
                applied += 1
            }
        }

        if applied > 0 {
            try context.save()
            try SnapshotService.capture(day: now, context: context)
        }
        return applied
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

    private static func targetAccount(for rule: RecurringRule, in accounts: [AssetAccount]) -> AssetAccount? {
        let active = accounts.filter { !$0.isArchived }
        if !rule.accountName.isEmpty {
            if let match = active.first(where: {
                $0.name == rule.accountName && $0.category == rule.category
            }) {
                return match
            }
            if let match = active.first(where: { $0.name == rule.accountName }) {
                return match
            }
        }
        return active.first(where: { $0.category == rule.category })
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
