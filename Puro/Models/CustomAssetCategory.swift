import Foundation
import SwiftData

/// 用户创建的首页分类。旧版仍可按正资产的 fixed 口径汇总其明细。
@Model
final class CustomAssetCategory {
    var id: UUID = UUID()
    var name: String = ""
    var symbolName: String = "shippingbox.fill"
    var sortOrder: Int = 0
    var isArchived: Bool = false

    init(id: UUID = UUID(), name: String, symbolName: String, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.sortOrder = sortOrder
    }
}

/// 用稳定 ID 关联分类、快照和分组。默认投资账户有独立的范围，“全部账户”没有。
struct GroupScope: Hashable, Sendable, Identifiable {
    let category: AssetCategory
    let customCategoryID: UUID?
    let investmentAccountID: UUID?

    init(category: AssetCategory, customCategoryID: UUID? = nil, investmentAccountID: UUID? = nil) {
        self.category = category
        self.customCategoryID = category == .fixed ? customCategoryID : nil
        self.investmentAccountID = category == .investment ? investmentAccountID : nil
    }

    var id: String { key }

    var key: String {
        if let customCategoryID { return Self.customKey(customCategoryID) }
        if category == .investment { return "investment:" + (investmentAccountID?.uuidString ?? "default") }
        return category.rawValue
    }

    static func customKey(_ id: UUID) -> String { "custom:" + id.uuidString }

    func includes(_ account: AssetAccount) -> Bool { account.groupScope == self }

    func visibleGroups(in groups: [AssetGroup]) -> [AssetGroup] {
        var seen = Set<UUID>()
        return groups.filter { $0.scopeKey == key && seen.insert($0.id).inserted }
    }
}

extension AssetAccount {
    var groupScope: GroupScope? {
        guard let category = AssetCategory(rawValue: categoryRaw) else { return nil }
        if category == .investment && investmentAccountID == nil && !investmentAccountName.isEmpty { return nil }
        return GroupScope(category: category, customCategoryID: customCategoryID, investmentAccountID: investmentAccountID)
    }

    var categoryKey: String {
        if categoryRaw == AssetCategory.fixed.rawValue, let customCategoryID {
            return GroupScope.customKey(customCategoryID)
        }
        return categoryRaw
    }
}
