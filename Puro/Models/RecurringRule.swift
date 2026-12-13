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
        accountName: String = ""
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
