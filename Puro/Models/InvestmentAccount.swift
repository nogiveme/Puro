import Foundation
import SwiftData

/// 投资账户（券商 / 基金平台）。持仓通过名称关联；空名称表示默认账户。
@Model
final class InvestmentAccount {
    var id: UUID = UUID()
    var name: String = ""
    var sortOrder: Int = 0
    var createdAt: Date = Date()

    init(name: String, sortOrder: Int = 0) {
        self.id = UUID()
        self.name = name
        self.sortOrder = sortOrder
        self.createdAt = Date()
    }
}
