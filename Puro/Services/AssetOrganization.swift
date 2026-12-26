import CryptoKit
import Foundation
import SwiftData

/// 调用方负责提交或回滚，便于把分类迁移和账户编辑放在同一个事务中。
@MainActor
enum AssetOrganization {
    struct Issue: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func validateScope(_ scope: GroupScope, in context: ModelContext) throws {
        if let id = scope.customCategoryID {
            let parents = try context.fetch(FetchDescriptor<CustomAssetCategory>()).filter { $0.id == id }
            guard parents.count == 1, parents.first?.isArchived == false else {
                throw Issue("资产类型尚未同步或已归档，请重新选择")
            }
        }
        if let id = scope.investmentAccountID {
            let parents = try context.fetch(FetchDescriptor<InvestmentAccount>()).filter { $0.id == id }
            guard parents.count == 1 else { throw Issue("投资账户已变化，请重新选择") }
        }
    }

    static func assignGroup(_ id: UUID?, to account: AssetAccount, in context: ModelContext) throws {
        guard let scope = account.groupScope else { throw Issue("请先核对明细的归属") }
        try validateScope(scope, in: context)
        let group = try group(id, in: scope, context: context)
        account.groupID = group?.id
        account.groupName = group?.name ?? ""
    }

    private static func group(_ id: UUID?, in scope: GroupScope, context: ModelContext) throws -> AssetGroup? {
        guard let id else { return nil }
        let matches = try context.fetch(FetchDescriptor<AssetGroup>()).filter { $0.id == id }
        guard matches.count == 1, let found = matches.first, found.scopeKey == scope.key else {
            throw Issue("所选分组已删除或不属于当前范围，请重新选择")
        }
        return found
    }

    static func move(
        _ account: AssetAccount, to customCategoryID: UUID?, groupID: UUID? = nil, in context: ModelContext
    ) throws {
        guard account.categoryRaw == AssetCategory.fixed.rawValue, !account.isArchived else {
            throw Issue("只能移动当前的估值明细")
        }
        let scope = GroupScope(category: .fixed, customCategoryID: customCategoryID)
        try validateScope(scope, in: context)
        let selected = try group(groupID, in: scope, context: context)
        if account.customCategoryID != customCategoryID {
            for rule in try context.fetch(FetchDescriptor<RecurringRule>())
            where rule.accountID == account.id || (rule.accountID == nil && rule.categoryRaw == account.categoryRaw
                                                 && rule.accountName == account.name) {
                rule.isEnabled = false
                rule.needsAccountSelection = true
                rule.reviewDueAt = nil
            }
        }
        if customCategoryID == nil && account.fixedTypeName == nil { account.fixedTypeName = "其他" }
        account.customCategoryID = customCategoryID
        account.groupID = selected?.id
        account.groupName = selected?.name ?? ""
        account.updatedAt = Date()
    }

    @discardableResult
    static func editGroup(
        _ group: AssetGroup?, name: String, scope: GroupScope, in context: ModelContext
    ) throws -> AssetGroup {
        try validateScope(scope, in: context)
        let name = trimmed(name)
        guard !name.isEmpty, name != "未分组" else { throw Issue("请使用有效的分组名称") }
        let existing = try context.fetch(FetchDescriptor<AssetGroup>()).filter { $0.scopeKey == scope.key }
        guard !existing.contains(where: { trimmed($0.name) == name && $0.id != group?.id }) else {
            throw Issue("本范围已有同名分组")
        }
        if let group {
            guard !group.isDeleted, !group.isLegacySource,
                  group.scopeKey == scope.key || group.scopeKey.isEmpty else {
                throw Issue("分组已变化，请重新选择")
            }
            group.scopeKey = scope.key
            group.name = name
            for account in try context.fetch(FetchDescriptor<AssetAccount>())
            where account.groupID == group.id && scope.includes(account) {
                account.groupName = name
            }
            return group
        }
        let created = AssetGroup(
            name: name,
            colorHex: AssetCategory.groupColorHex(at: existing.count),
            sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1,
            scopeKey: scope.key
        )
        context.insert(created)
        return created
    }

    static func deleteGroup(_ group: AssetGroup, scope: GroupScope, in context: ModelContext) throws {
        guard group.scopeKey == scope.key, !group.isDeleted else { throw Issue("分组已变化，请重新选择") }
        for account in try context.fetch(FetchDescriptor<AssetAccount>())
        where account.groupID == group.id && scope.includes(account) {
            account.groupID = nil
            account.groupName = ""
        }
        context.delete(group)
    }

    @discardableResult
    static func editCategory(
        _ category: CustomAssetCategory?, name: String, symbol: String, in context: ModelContext
    ) throws -> CustomAssetCategory {
        let name = trimmed(name)
        let all = try context.fetch(FetchDescriptor<CustomAssetCategory>())
        guard !name.isEmpty else { throw Issue("请输入资产类型名称") }
        guard !AssetCategory.allCases.contains(where: { $0.title == name }),
              !all.contains(where: { trimmed($0.name) == name && $0.id != category?.id }) else {
            throw Issue("已有同名资产类型，请更换名称或恢复归档")
        }
        if let category {
            guard !category.isDeleted else { throw Issue("资产类型已移除，请重新选择") }
            category.name = name
            category.symbolName = symbol
            return category
        }
        let created = CustomAssetCategory(
            name: name, symbolName: symbol, sortOrder: (all.map(\.sortOrder).max() ?? -1) + 1
        )
        context.insert(created)
        return created
    }

    static func archiveCategory(_ category: CustomAssetCategory, in context: ModelContext) throws {
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        guard !accounts.contains(where: { !$0.isArchived && $0.customCategoryID == category.id }) else {
            throw Issue("此类型仍有明细，请先移动或归档明细")
        }
        category.isArchived = true
    }

    /// 在两台设备独立迁移同一旧组时，生成相同的业务 ID。
    static func migratedID(source: String, key: String) -> UUID {
        let digest = Array(SHA256.hash(data: Data(("Puro.group.v1/" + key + "/" + source).utf8)))
        return UUID(uuid: (
            digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
        ))
    }

    /// 旧分组以名称关联，按实际引用拆分。名称有歧义时保留旧名，等用户核对。
    static func migrate(in context: ModelContext) throws {
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let brokers = try context.fetch(FetchDescriptor<InvestmentAccount>())
        var groups = try context.fetch(FetchDescriptor<AssetGroup>())
        let legacy = groups.filter { $0.scopeKey.isEmpty }
        // 两台离线设备都进行了迁移时，CloudKit 可能同步回两个不同的持久对象。
        // 只去掉业务 ID、来源与内容均相同的拷贝。
        var copies: [UUID: AssetGroup] = [:]
        groups.removeAll { group in
            guard !group.scopeKey.isEmpty else { return false }
            if let prior = copies[group.id], prior.scopeKey == group.scopeKey, prior.legacyGroupID == group.legacyGroupID,
               prior.name == group.name, prior.sortOrder == group.sortOrder, prior.colorHex == group.colorHex {
                context.delete(group)
                return true
            }
            copies[group.id] = group
            return false
        }
        for account in accounts {
            if account.category == .investment, account.investmentAccountID == nil,
               !account.investmentAccountName.isEmpty {
                let matches = brokers.filter { $0.name == account.investmentAccountName }
                if matches.count == 1 { account.investmentAccountID = matches[0].id }
            }
            if account.category == .fixed, account.customCategoryID == nil, account.fixedTypeName == nil,
               ["房产", "车位", "汽车", "摩托车", "自行车", "电子设备", "摄影器材", "家具家电",
                "工具", "珠宝腕表", "艺术收藏"].contains(account.institution) {
                account.fixedTypeName = account.institution
            }

            let name = trimmed(account.groupName)
            guard account.groupID == nil, !name.isEmpty, let scope = account.groupScope else { continue }
            let matches = legacy.filter { trimmed($0.name) == name }
            guard matches.count <= 1 else { continue }
            let source = matches.first
            let id = migratedID(source: source?.id.uuidString ?? "name:" + name, key: scope.key)
            let migrated: AssetGroup
            if let found = groups.first(where: { $0.id == id && $0.scopeKey == scope.key }) {
                migrated = found
            } else {
                guard !groups.contains(where: { $0.scopeKey == scope.key && trimmed($0.name) == name }) else {
                    continue
                }
                migrated = AssetGroup(name: name, colorHex: source?.colorHex ?? "#556DEA",
                                      sortOrder: source?.sortOrder ?? 0, scopeKey: scope.key)
                migrated.id = id
                migrated.legacyGroupID = source?.id
                groups.append(migrated)
                context.insert(migrated)
            }
            source?.isLegacySource = true
            account.groupID = migrated.id
            account.groupName = migrated.name
        }
        if context.hasChanges { try context.save() }
    }
}
