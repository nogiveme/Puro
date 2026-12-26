import Foundation
import SwiftData

/// 固定资产的物品类型独立于首页分类、资金机构和分组。
@Model
final class FixedAssetKind {
    var id: UUID = UUID()
    var name: String = ""
    var symbolName: String = "shippingbox.fill"
    var sortOrder: Int = 0

    init(id: UUID = UUID(), name: String, symbolName: String, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.sortOrder = sortOrder
    }
}

/// 一次真实的收还款或处置。id 关联同批余额变动，撤销保留原单和反向记录。
@Model
final class BusinessEvent {
    var id: UUID = UUID()
    var itemID: UUID = UUID()
    var cashID: UUID?
    var cashName: String = ""
    var actionRaw: String = ""
    var principalCents: Int64 = 0
    var interestCents: Int64 = 0
    var createdAt: Date = Date()
    var note: String = ""
    var reversedAt: Date?

    init(
        id: UUID, item: AssetAccount, cash: AssetAccount?, movement: BusinessMovement,
        note: String, date: Date
    ) {
        self.id = id
        itemID = item.id
        cashID = cash?.id
        cashName = cash?.name ?? ""
        actionRaw = movement.action.rawValue
        principalCents = movement.principal
        interestCents = movement.interest
        createdAt = date
        self.note = note
    }

    var title: String {
        BusinessAction(rawValue: actionRaw)?.title ?? "历史变动"
    }
}
