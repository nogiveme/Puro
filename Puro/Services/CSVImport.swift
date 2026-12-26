import Foundation
import SwiftData

/// 先预览定义、归属和冲突，再在独立上下文中重新检查并提交。
struct CSVImportPreview: Identifiable {
    let id = UUID()
    let text: String
    var additions: [CSVDefinition] = []
    var accounts: [CSVAccountRow] = []
    var skipped: [String] = []
    var issues: [String] = []

    var canSave: Bool { issues.isEmpty && (!additions.isEmpty || !accounts.isEmpty) }
}

@MainActor
extension CSVService {
    static func preview(text: String, context: ModelContext) throws -> CSVImportPreview {
        let file = try decode(text)
        var plan = CSVImportPreview(text: text)
        plan.issues = file.issues
        var definitions = try definitions(in: context)
        for item in file.definitions {
            if let existing = definitions.first(where: { $0.id == item.id }) {
                if item.kind != existing.kind || item.name != existing.name || item.scope != existing.scope ||
                    item.archived != existing.archived {
                    plan.issues.append("「\(item.name)」与已有定义「\(existing.name)」的标识冲突")
                }
                continue
            }
            // 未归属旧组仅用于迁移与认领。同名旧组保留各自的 ID，不能合并。
            let pendingLegacyGroup = item.kind == .group && item.scope.isEmpty
            if (!pendingLegacyGroup && definitions.contains(where: {
                $0.kind == item.kind && $0.name == item.name && $0.scope == item.scope
            })) || (item.kind == .category && AssetCategory.allCases.contains { $0.title == item.name }) {
                plan.issues.append("「\(item.name)」名称相同但标识不同，请先重新命名")
                continue
            }
            definitions.append(item)
            plan.additions.append(item)
        }

        let known = Set(definitions.filter { $0.kind == .category }.map { GroupScope.customKey($0.id) }
            + definitions.filter { $0.kind == .broker }.map { "investment:" + $0.id.uuidString }
            + AssetCategory.allCases.map { GroupScope(category: $0).key } + [""])
        for item in plan.additions where item.kind == .group && !known.contains(item.scope) {
            plan.issues.append("分组「\(item.name)」缺少所属分类或投资账户定义")
        }

        let existing = try context.fetch(FetchDescriptor<AssetAccount>())
        let existingIDs = Set(existing.map(\.id))
        var importedIDs: [UUID: CSVAccountRow] = [:]
        for var row in file.accounts {
            if let id = row.id {
                if existingIDs.contains(id) {
                    plan.skipped.append(row.name + "（已存在，保留账本原值）")
                    continue
                }
                if let earlier = importedIDs[id] {
                    if earlier == row {
                        plan.skipped.append(row.name)
                    } else {
                        plan.issues.append("「\(row.name)」与「\(earlier.name)」的明细标识重复且内容不一致")
                    }
                    continue
                }
                importedIDs[id] = row
            }
            do {
                if let id = row.customCategoryID {
                    guard row.category == .fixed, let parent = definitions.first(where: {
                        $0.kind == .category && $0.id == id && (!$0.archived || row.isArchived)
                    }) else { throw CSVError.invalid("未找到有效的自定义资产类型") }
                    row.customCategoryName = parent.name
                } else if !row.customCategoryName.isEmpty {
                    throw CSVError.invalid("自定义资产类型缺少标识")
                }
                if let id = row.investmentAccountID {
                    guard row.category == .investment || row.category == .liquid,
                          let broker = definitions.first(where: { $0.kind == .broker && $0.id == id })
                    else { throw CSVError.invalid("未找到所属投资账户") }
                    if row.category == .investment { row.investmentAccountName = broker.name }
                } else if row.id == nil && row.category == .investment && !row.investmentAccountName.isEmpty {
                    let name = row.investmentAccountName
                    row.investmentAccountID = try resolveLegacy(kind: .broker, name: name, scope: "",
                                                                definitions: &definitions, plan: &plan)
                }
                let scope = GroupScope(category: row.category, customCategoryID: row.customCategoryID,
                                       investmentAccountID: row.investmentAccountID)
                if let id = row.groupID {
                    guard row.category != .investment || row.investmentAccountID != nil ||
                            row.investmentAccountName.isEmpty else {
                        throw CSVError.invalid("需先核对持仓所属投资账户")
                    }
                    guard let group = definitions.first(where: {
                        $0.id == id && $0.kind == .group && $0.scope == scope.key
                    }) else { throw CSVError.invalid("分组缺失或归属不同") }
                    row.groupName = group.name
                } else if !row.groupName.isEmpty {
                    if row.id == nil {
                        let name = row.groupName
                        row.groupID = try resolveLegacy(kind: .group, name: name, scope: scope.key,
                                                        definitions: &definitions, plan: &plan)
                    }
                    // 新文件中只有旧名称的分组仍待用户认领，不能据同名强行合并。
                }
                if row.id == nil, existing.contains(where: {
                    $0.name == row.name && $0.ticker == row.ticker && $0.institution == row.institution &&
                    $0.groupScope == scope && $0.groupID == row.groupID && $0.balance == row.balance &&
                    $0.isArchived == row.isArchived
                }) || plan.accounts.contains(row) {
                    plan.skipped.append(row.name)
                } else {
                    plan.accounts.append(row)
                }
            } catch {
                plan.issues.append("「\(row.name)」\(error.localizedDescription)")
            }
        }
        return plan
    }

    private static func resolveLegacy(
        kind: CSVDefinition.Kind, name: String, scope: String, definitions: inout [CSVDefinition],
        plan: inout CSVImportPreview
    ) throws -> UUID {
        let matches = definitions.filter { $0.kind == kind && $0.name == name && $0.scope == scope }
        guard matches.count < 2 else { throw CSVError.invalid("旧名称「\(name)」匹配多项") }
        if let match = matches.first { return match.id }
        let id = AssetOrganization.migratedID(source: "csv/" + kind.rawValue + "/" + name, key: scope)
        guard !definitions.contains(where: { $0.id == id }) else {
            throw CSVError.invalid("旧名称「\(name)」对应的定义已变更，请核对后重试")
        }
        let definition = CSVDefinition(kind: kind, id: id, name: name, order: definitions.count,
                                       scope: scope, color: "#556DEA")
        definitions.append(definition)
        plan.additions.append(definition)
        return definition.id
    }

    static func importAccounts(
        from text: String, context: ModelContext, expected: CSVImportPreview? = nil
    ) throws -> Int {
        let staging = ModelContext(context.container)
        staging.autosaveEnabled = false
        let plan = try preview(text: text, context: staging)
        if let issue = plan.issues.first { throw CSVError.invalid(issue) }
        if let expected, !expected.canSave || expected.text != text || expected.accounts != plan.accounts ||
            expected.additions != plan.additions || expected.skipped != plan.skipped {
            throw CSVError.invalid("账本已变化，请重新预览")
        }
        guard plan.canSave else { return 0 }
        for item in plan.additions {
            switch item.kind {
            case .category:
                let custom = CustomAssetCategory(id: item.id, name: item.name, symbolName: item.symbol, sortOrder: item.order)
                custom.isArchived = item.archived
                staging.insert(custom)
            case .fixedKind:
                staging.insert(FixedAssetKind(id: item.id, name: item.name, symbolName: item.symbol, sortOrder: item.order))
            case .broker:
                let broker = InvestmentAccount(name: item.name, sortOrder: item.order)
                broker.id = item.id
                staging.insert(broker)
            case .group:
                let group = AssetGroup(name: item.name, colorHex: item.color, sortOrder: item.order, scopeKey: item.scope)
                group.id = item.id
                group.legacyGroupID = item.legacyGroupID
                group.isLegacySource = item.archived && item.scope.isEmpty
                staging.insert(group)
            }
        }
        let old = try staging.fetch(FetchDescriptor<AssetAccount>())
        let nextOrder = (old.map(\.sortOrder).max() ?? -1) + 1
        let accounts = makeAccounts(from: plan.accounts, startingOrder: nextOrder)
        for account in accounts {
            staging.insert(account)
            if abs(account.balance) > 0.004 {
                staging.insert(BalanceRecord(account: account, delta: account.balance, resultingBalance: account.balance,
                                             type: .adjustment, note: "CSV 导入"))
            }
        }
        if accounts.isEmpty { try staging.save() }
        else { try SnapshotService.captureToday(context: staging) }
        return accounts.count
    }
}
