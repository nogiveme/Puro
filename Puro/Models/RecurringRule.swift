import Foundation
import SwiftData

/// 自动记账规则（Phase 2 起由启动流程执行）。
@Model
final class RecurringRule {
    var id: UUID = UUID()
    var title: String = ""
    /// 正数为收入，负数为支出。
    var amount: Double = 0
    var categoryRaw: String = AssetCategory.liquid.rawValue
    var frequencyRaw: String = RecurringFrequency.monthly.rawValue
    var dayOfMonth: Int = 1
    var isEnabled: Bool = true
    var nextRunDate: Date = Date()
    var note: String = ""
    var accountName: String = ""
    var accountID: UUID?
    /// 旧名称匹配失败后不可重新猜测，避免同名新账户继承旧规则。
    var needsAccountSelection: Bool = false
    var reviewDueAt: Date?
    var createdAt: Date = Date()

    init(
        title: String,
        amount: Double,
        category: AssetCategory = .liquid,
        frequency: RecurringFrequency = .monthly,
        dayOfMonth: Int = 1,
        isEnabled: Bool = true,
        nextRunDate: Date = Date(),
        note: String = "",
        accountName: String = "",
        accountID: UUID? = nil
    ) {
        self.id = UUID()
        self.title = title
        self.amount = amount
        self.categoryRaw = category.rawValue
        self.frequencyRaw = frequency.rawValue
        self.dayOfMonth = dayOfMonth
        self.isEnabled = isEnabled
        self.nextRunDate = nextRunDate
        self.note = note
        self.accountName = accountName
        self.accountID = accountID
        self.createdAt = Date()
    }
}

extension RecurringRule {
    var category: AssetCategory {
        AssetCategory(rawValue: categoryRaw) ?? .liquid
    }

    var frequency: RecurringFrequency {
        RecurringFrequency(rawValue: frequencyRaw) ?? .monthly
    }
}
