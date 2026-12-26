import Foundation
import SwiftData

enum ObligationKind: String, CaseIterable, Identifiable {
    case borrowed, advance, deposit, reimbursement, personalLoan, mortgage, autoLoan, creditCard, huabei, other
    var id: String { rawValue }

    static func options(_ category: AssetCategory) -> [Self] {
        category == .receivable ? [.borrowed, .advance, .deposit, .reimbursement, .other]
            : [.personalLoan, .mortgage, .autoLoan, .creditCard, .huabei, .other]
    }

    var title: String {
        switch self {
        case .borrowed: "借出"
        case .advance: "垫付"
        case .deposit: "押金"
        case .reimbursement: "报销"
        case .personalLoan: "个人借款"
        case .mortgage: "房贷"
        case .autoLoan: "车贷"
        case .creditCard: "信用卡欠款"
        case .huabei: "花呗"
        case .other: "其他"
        }
    }

    var symbol: String {
        switch self {
        case .mortgage: "house"
        case .autoLoan: "car"
        case .creditCard: "creditcard"
        case .huabei: "wallet.pass"
        default: "person"
        }
    }
}

extension AssetAccount {
    /// 券商现金由持仓导入校准，不出现在普通转账和收还款的资金菜单中。
    var isSettlementCash: Bool {
        !isArchived && categoryRaw == AssetCategory.liquid.rawValue &&
        investmentAccountID == nil && holdingCheckedAt == nil && institution != "证券账户"
    }

    var businessTitle: String {
        if category == .fixed { return name }
        if let counterparty, !counterparty.isEmpty { return counterparty }
        return name
    }

    var overdue: Bool {
        guard !isArchived, balance > 0, let dueDate, dueDayOfMonth == nil else { return false }
        return dueDate < Calendar.current.startOfDay(for: Date())
    }
}

/// 打开表单时保留上一版的业务字段。独立换图只改引用，可以和编辑表单并存。
struct BusinessDraft {
    let category: AssetCategory
    let customCategoryID: UUID?
    let id: UUID
    let existing: Bool
    var name: String
    var balance: String
    var counterparty: String
    var reasonKind: ObligationKind
    var occurrenceDate: Date?
    var dueDate: Date?
    var monthlyDueDay: Int?
    var typeName: String
    var symbol: String
    var purchasePrice: String
    var purchaseDate: Date?
    var note: String
    var groupID: UUID?
    var groupChosen = false
    var artworkID: String?
    var productID: String?
    var sendsFunds = false
    var cashID: UUID?
    private let original: Original?

    private struct Original: Equatable {
        let name, category, legacy, group, symbol, note: String
        let peer, type, kind: String?
        let groupID, custom: UUID?
        let balance: Double
        let purchase: Double?
        let occurred, due, purchaseDate: Date?
        let dueDay: Int?

        init(_ item: AssetAccount) {
            name = item.name
            category = item.categoryRaw
            legacy = item.institution
            symbol = item.symbolName
            group = item.groupName
            note = item.note
            peer = item.counterparty
            type = item.fixedTypeName
            kind = item.obligationKind
            groupID = item.groupID
            custom = item.customCategoryID
            balance = item.balance
            purchase = item.fixedPurchasePrice
            occurred = item.occurrenceDate
            due = item.dueDate
            purchaseDate = item.fixedPurchaseDate
            dueDay = item.dueDayOfMonth
        }
    }

    init(category: AssetCategory, item: AssetAccount? = nil, customCategoryID: UUID? = nil, groupID: UUID? = nil) {
        self.category = category
        self.customCategoryID = item?.customCategoryID ?? customCategoryID
        id = item?.id ?? UUID()
        existing = item != nil
        original = item.map(Original.init)
        name = item?.name ?? ""
        balance = item.map { MoneyFormat.editableNumber($0.balance) } ?? ""
        counterparty = item?.counterparty ?? ""
        reasonKind = item?.obligationKind.flatMap(ObligationKind.init(rawValue:)) ?? .other
        occurrenceDate = item?.occurrenceDate
        dueDate = item?.dueDate
        monthlyDueDay = item?.dueDayOfMonth
        typeName = item?.fixedTypeName ?? ""
        symbol = item?.symbolName ?? category.symbolName
        purchasePrice = item?.fixedPurchasePrice.map(MoneyFormat.editableNumber) ?? ""
        purchaseDate = item?.fixedPurchaseDate
        note = item?.note ?? ""
        self.groupID = item?.groupID ?? groupID
        artworkID = item?.artworkID
        productID = item?.productID
    }

    func matches(_ item: AssetAccount) -> Bool {
        !item.isArchived && item.id == id && original == Original(item)
    }
}

@MainActor
enum BusinessLedger {
    /// 账本、两边流水、业务记录和当日快照在同一个隔离上下文提交。
    private static func change(in container: ModelContainer, _ body: (ModelContext) throws -> Bool) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        defer { if context.hasChanges { context.rollback() } }
        if try body(context) { try SnapshotService.captureToday(context: context) }
        if context.hasChanges { try context.save() }
    }

    private static func find(_ id: UUID, in context: ModelContext) throws -> AssetAccount {
        let matches = try context.fetch(FetchDescriptor<AssetAccount>(predicate: #Predicate { $0.id == id }))
        guard matches.count == 1, let item = matches.first else { throw BusinessError.stale }
        return item
    }

    static func save(_ draft: BusinessDraft, in container: ModelContainer) throws {
        try change(in: container) { context in
            let date = Date()
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let peer = draft.counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
            let fixed = draft.category == .fixed
            guard fixed || draft.category == .liability || draft.category == .receivable else {
                throw BusinessError.stale
            }
            guard !name.isEmpty else { throw BusinessError(fixed ? "请填写物品名称。" : "请填写事由。") }
            let cents = try BusinessMovement.cents(draft.balance)
            let item: AssetAccount
            if draft.existing {
                item = try find(draft.id, in: context)
                guard draft.matches(item) else { throw BusinessError.stale }
            } else {
                let all = try context.fetch(FetchDescriptor<AssetAccount>())
                guard !all.contains(where: { $0.id == draft.id }) else { throw BusinessError.stale }
                item = AssetAccount(name: name, category: draft.category, brandHex: draft.category.defaultBrandHex)
                item.id = draft.id
                item.sortOrder = (all.filter { $0.category == draft.category }.map(\.sortOrder).max() ?? -1) + 1
                item.customCategoryID = draft.customCategoryID
                context.insert(item)
            }
            guard item.category == draft.category, item.customCategoryID == draft.customCategoryID else {
                throw BusinessError.stale
            }
            if fixed {
                if let categoryID = draft.customCategoryID {
                    let categories = try context.fetch(FetchDescriptor<CustomAssetCategory>()).filter {
                        $0.id == categoryID && !$0.isArchived
                    }
                    guard categories.count == 1, let category = categories.first else { throw BusinessError.stale }
                    if !draft.existing { item.symbolName = category.symbolName }
                } else {
                    guard !draft.typeName.isEmpty else { throw BusinessError("请选择资产类型。") }
                    item.fixedTypeName = draft.typeName
                    item.symbolName = draft.symbol
                }
                item.fixedPurchaseDate = draft.purchaseDate
                if draft.purchasePrice != (item.fixedPurchasePrice.map(MoneyFormat.editableNumber) ?? "") {
                    item.fixedPurchasePrice = draft.purchasePrice.isEmpty ? nil :
                        try PaymentAmount.yuan(BusinessMovement.cents(draft.purchasePrice))
                }
            } else {
                guard !peer.isEmpty else { throw BusinessError(draft.category == .liability ? "请填写债权人。" : "请填写欠款人。") }
                guard ObligationKind.options(draft.category).contains(draft.reasonKind) else { throw BusinessError.stale }
                if let day = draft.monthlyDueDay {
                    guard (1...31).contains(day), draft.category == .liability, draft.dueDate == nil else {
                        throw BusinessError("请重新选择到期日。")
                    }
                }
                if let start = draft.occurrenceDate, let end = draft.dueDate,
                   Calendar.current.compare(start, to: end, toGranularity: .day) == .orderedDescending {
                    throw BusinessError("约定日期不能早于发生日。")
                }
                if item.artworkID != nil, draft.reasonKind != .creditCard || peer != item.counterparty {
                    throw BusinessError("请先移除原卡面，再修改债权人或类型。")
                }
                if !draft.existing, draft.reasonKind == .creditCard, let artwork = draft.artworkID {
                    item.artworkID = artwork
                    item.productID = draft.productID
                    item.cardSource = "catalog"
                }
                if draft.existing, item.obligationKind != draft.reasonKind.rawValue || item.counterparty != peer {
                    for binding in try context.fetch(FetchDescriptor<CaptureBinding>())
                    where binding.accountID == item.id && binding.endedAt == nil {
                        binding.endedAt = date
                    }
                }
                item.symbolName = draft.reasonKind.symbol
                item.counterparty = peer
                item.obligationKind = draft.reasonKind.rawValue
                item.occurrenceDate = draft.occurrenceDate
                item.dueDate = draft.dueDate
                item.dueDayOfMonth = draft.monthlyDueDay
            }
            item.name = name
            item.note = draft.note
            item.updatedAt = date
            if draft.groupChosen || !draft.existing || draft.groupID != nil || item.groupName.isEmpty {
                try AssetOrganization.assignGroup(draft.groupID, to: item, in: context)
            }
            if draft.sendsFunds {
                guard !fixed, !draft.existing, draft.reasonKind != .creditCard,
                      draft.reasonKind != .huabei else { throw BusinessError.stale }
                let movement = try BusinessMovement(
                    action: draft.category == .receivable ? .lend : .borrow, outstanding: 0, principal: cents
                )
                try apply(movement, to: item, cashID: draft.cashID, note: draft.note, date: date, in: context)
                return true
            }
            // 旧版允许更高的小数精度，单独改名称、日期或分组时保留原始余额。
            if draft.existing && draft.balance == MoneyFormat.editableNumber(item.balance) { return false }
            let amount = try PaymentAmount.yuan(cents)
            guard amount != item.balance else { return !draft.existing }
            let label = fixed ? (draft.existing ? "调整估值" : "初始估值") :
                (draft.existing ? "校准未结金额" : "初始未结金额")
            let delta = amount - item.balance
            item.balance = amount
            context.insert(BalanceRecord(
                account: item, delta: delta, resultingBalance: amount,
                type: draft.existing ? .balanceUpdate : .adjustment, note: label, date: date
            ))
            return true
        }
    }

    static func settle(
        _ original: BusinessDraft, principal: Int64, interest: Int64 = 0,
        cashID: UUID?, note: String = "", in container: ModelContainer
    ) throws {
        try change(in: container) { context in
            let item = try find(original.id, in: context)
            guard original.matches(item), item.disposedAt == nil else { throw BusinessError.stale }
            let action: BusinessAction
            switch item.category {
            case .receivable: action = .collect
            case .liability: action = .repay
            case .fixed: action = .sell
            default: throw BusinessError.stale
            }
            let movement = try BusinessMovement(
                action: action, outstanding: PaymentAmount.cents(item.balance), principal: principal, interest: interest
            )
            try apply(movement, to: item, cashID: cashID, note: note, date: Date(), in: context)
            return true
        }
    }

    private static func apply(
        _ movement: BusinessMovement, to item: AssetAccount, cashID: UUID?,
        note: String, date: Date, in context: ModelContext
    ) throws {
        let cash: AssetAccount?
        if movement.cashDelta != 0 {
            guard let cashID else { throw BusinessError("请选择本次收付款的资金来源或去向。") }
            let selected = try find(cashID, in: context)
            guard selected.isSettlementCash else { throw BusinessError("资金条目已变化，请重新选择。") }
            cash = selected
        } else {
            cash = nil
        }
        let event = BusinessEvent(id: UUID(), item: item, cash: cash, movement: movement, note: note, date: date)
        context.insert(event)
        try write(item, delta: movement.itemDelta, other: cash, groupID: event.id, label: event.title, date: date, in: context)
        if let cash {
            try write(cash, delta: movement.cashDelta, other: item, groupID: event.id, label: event.title, date: date, in: context)
        }
        if movement.action == .sell {
            item.disposedAt = date
            item.isArchived = true
            for rule in try context.fetch(FetchDescriptor<RecurringRule>()) where rule.accountID == item.id {
                rule.isEnabled = false
            }
        }
    }

    private static func write(
        _ item: AssetAccount, delta: Int64, other: AssetAccount?, groupID: UUID,
        label: String, date: Date, reversing: UUID? = nil, in context: ModelContext
    ) throws {
        let after = try BusinessMovement.adding(delta, to: PaymentAmount.cents(item.balance))
        item.balance = try PaymentAmount.yuan(after)
        item.updatedAt = date
        let record = BalanceRecord(
            account: item, delta: try PaymentAmount.yuan(delta), resultingBalance: item.balance,
            type: other == nil ? .adjustment : .transfer, note: label, date: date,
            transferGroupID: groupID, counterparty: other
        )
        record.reversesRecordID = reversing
        context.insert(record)
    }

    static func undo(_ eventID: UUID, in container: ModelContainer) throws {
        try change(in: container) { context in
            let events = try context.fetch(FetchDescriptor<BusinessEvent>())
            let matches = events.filter { $0.id == eventID }
            guard matches.count == 1, let event = matches.first, event.reversedAt == nil,
                  let action = BusinessAction(rawValue: event.actionRaw) else { throw BusinessError.stale }
            guard !events.contains(where: {
                $0.itemID == event.itemID && $0.reversedAt == nil && $0.createdAt > event.createdAt
            }) else { throw BusinessError("请先撤销这笔明细中最近一次变动。") }
            let item = try find(event.itemID, in: context)
            let cash = try event.cashID.map { try find($0, in: context) }
            guard item.isArchived == (action == .sell), cash?.isSettlementCash != false,
                  action != .sell || item.disposedAt == event.createdAt else { throw BusinessError.stale }
            let all = try context.fetch(FetchDescriptor<BalanceRecord>())
            let legs = all.filter { $0.transferGroupID == eventID }
            let ids = Set([item.id, event.cashID].compactMap { $0 })
            guard legs.count == ids.count, Set(legs.map(\.accountID)) == ids else { throw BusinessError.stale }
            let originalIDs = Set(legs.map(\.id))
            let linked = try context.fetch(FetchDescriptor<CapturePosting>()).contains {
                $0.reversedAt == nil && $0.matchedRecordID.map(originalIDs.contains) == true
            }
            guard !linked else { throw BusinessError("请先处理已关联的截图记账记录。") }
            guard !all.contains(where: { record in
                record.reversesRecordID.map(originalIDs.contains) == true ||
                    (ids.contains(record.accountID) && record.date > event.createdAt &&
                     record.recordType == .balanceUpdate && record.captureEntryID == nil)
            }) else { throw BusinessError("金额已另行校准，请核对实际金额后手动调整。") }
            let reversalID = UUID()
            let now = Date()
            for record in legs {
                let target = record.accountID == item.id ? item : cash
                guard let target, target.categoryRaw == record.categoryRaw else { throw BusinessError.stale }
                let delta = try PaymentAmount.cents(record.delta)
                guard delta != Int64.min else { throw BusinessError.invalidMoney }
                try write(
                    target, delta: -delta, other: target.id == item.id ? cash : item,
                    groupID: reversalID, label: "撤销" + event.title, date: now, reversing: record.id, in: context
                )
            }
            if action == .sell {
                item.isArchived = false
                item.disposedAt = nil
            }
            event.reversedAt = now
            return true
        }
    }

    static func move(_ original: BusinessDraft, to category: UUID?, groupID: UUID?, in container: ModelContainer) throws {
        try change(in: container) { context in
            let item = try find(original.id, in: context)
            guard original.matches(item), item.category == .fixed else { throw BusinessError.stale }
            try AssetOrganization.move(item, to: category, groupID: groupID, in: context)
            return true
        }
    }
}
