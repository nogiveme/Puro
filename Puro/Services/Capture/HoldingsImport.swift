import Foundation
import SwiftData

@Model
final class HoldingsBatch {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var brokerName: String = ""
    var payload: Data = Data()
    var undoneAt: Date?

    init(plan: HoldingsPlan, now: Date) throws {
        id = plan.requestID
        createdAt = now
        brokerName = plan.title
        payload = try JSONEncoder().encode(plan)
    }

    func decoded() throws -> HoldingsPlan {
        try JSONDecoder().decode(HoldingsPlan.self, from: payload)
    }
}

/// 只保存本批涉及的字段。更名、归档、行情或手工更新都会使旧预览失效。
struct HoldingState: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var category: AssetCategory
    var balance: Double
    var ticker = ""
    var kind = InvestmentSubType.other
    var quantity = 0.0
    var cost = 0.0
    var status = ""
    var brokerID: UUID?
    var broker = ""
    var listedETF = false
    var checkedAt: Date?
    var quoteAt: Date?
    var updatedAt: Date?
    var changePercent = 0.0
    var archived = false

    init(id: UUID, name: String, category: AssetCategory, balance: Double) {
        self.id = id
        self.name = name
        self.category = category
        self.balance = balance
    }

    init(_ account: AssetAccount) {
        self.init(id: account.id, name: account.name, category: account.category, balance: account.balance)
        ticker = account.ticker
        kind = account.subType
        quantity = account.shares
        cost = account.costBasis
        status = account.costStatusRaw
        brokerID = account.investmentAccountID
        broker = account.investmentAccountName
        listedETF = account.isExchangeTradedFund
        checkedAt = account.holdingCheckedAt
        quoteAt = account.quoteFetchedAt
        updatedAt = account.updatedAt
        changePercent = account.dayChangePercent
        archived = account.isArchived
    }

    func apply(to account: AssetAccount, now: Date) {
        account.name = name
        account.balance = balance
        account.ticker = ticker
        account.subTypeRaw = kind.rawValue
        account.shares = quantity
        account.costBasis = cost
        account.costStatusRaw = status
        account.investmentAccountID = brokerID
        account.investmentAccountName = broker
        account.isExchangeTradedFund = listedETF
        account.holdingCheckedAt = checkedAt
        account.quoteFetchedAt = quoteAt
        account.dayChangePercent = changePercent
        account.updatedAt = now
        account.isArchived = archived
    }
}

struct HoldingsPlan: Equatable, Codable {
    struct Change: Equatable, Codable, Identifiable {
        let before: HoldingState?
        var after: HoldingState
        var id: UUID { after.id }
        var delta: Double { after.balance - (before?.balance ?? 0) }
        var modified: Bool { before != after }
    }
    var requestID: UUID
    var ids: [UUID]
    var fingerprints: [String]
    var brokerID: UUID?
    var brokerName: String
    var createBroker: Bool
    var observedAt: Date
    var changes: [Change] = []
    var newerPrices: [String] = []
    var notices: [String] = []
    var title: String { brokerName.isEmpty ? "默认账户" : brokerName }
    var delta: Double { changes.reduce(0) { $0 + $1.delta } }
    var changed: [Change] { changes.filter(\.modified) }
}

@MainActor
enum HoldingsImport {
    static func preview(_ input: HoldingsInput, accounts: [AssetAccount],
                        brokers: [InvestmentAccount]) throws -> HoldingsPlan {
        let brokerID: UUID?
        let brokerName: String
        switch input.destination {
        case .unselected: throw HoldingsIssue("先选择目标投资账户。")
        case .create:
            brokerID = input.brokerID
            brokerName = input.brokerName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !brokerName.isEmpty, !brokers.contains(where: { $0.name == brokerName }) else {
                throw HoldingsIssue("请使用新的投资账户名称，或选择已有账户。")
            }
        case .existing(let id):
            guard let broker = brokers.first(where: { $0.id == id }) else {
                throw HoldingsIssue("投资账户已变化，请重新选择。")
            }
            brokerID = id
            brokerName = broker.name
        case .unassigned:
            brokerID = nil
            brokerName = ""
        }
        guard brokers.filter({ $0.name == brokerName }).count <= 1 else {
            throw HoldingsIssue("投资账户重名，请先在账户管理中区分。")
        }
        guard !input.rows.isEmpty, input.rows.count <= 500, input.observedAt <= Date() else {
            throw HoldingsIssue("请核对持仓日期及明细行数，最多一次核对 500 行。")
        }
        guard !input.sourceIDs.isEmpty else { throw HoldingsIssue("请先选择持仓截图。") }
        guard Set(accounts.map(\.id)).count == accounts.count else {
            throw HoldingsIssue("账本中存在重复账户标识，请核对同步状态后重试。")
        }
        var plan = HoldingsPlan(requestID: input.requestID, ids: input.sourceIDs,
                                fingerprints: input.fingerprints, brokerID: brokerID, brokerName: brokerName,
                                createBroker: input.destination == .create, observedAt: input.observedAt)
        let positions = accounts.filter { item in
            guard !item.isArchived, item.category == .investment else { return false }
            if let id = item.investmentAccountID { return id == brokerID }
            return item.investmentAccountName == brokerName
        }
        var seen = Set<String>()
        var sum = Decimal()
        var quantityChanges = false
        for row in input.rows {
            let values = try row.validated()
            let code = row.ticker
            guard seen.insert(code).inserted else {
                throw HoldingsIssue("\(code) 跨屏数据冲突，请核对并保留一行。")
            }
            let isETF = HoldingsMarket.isETF(code)
            let matches = positions.filter { $0.ticker == code && $0.usesExchangeQuotes }
            guard matches.count <= 1 else { throw HoldingsIssue("\(code) 在同一账户重复，请先整理旧持仓。") }
            if matches.isEmpty, positions.contains(where: { $0.ticker.isEmpty && $0.name == row.name }) {
                throw HoldingsIssue("\(row.name) 已有无代码持仓，请先在持仓详情补全代码。")
            }
            sum += HoldingsNumber.round(Decimal(values.value))
            let old = matches.first.map(HoldingState.init)
            if let old, old.name != row.name {
                plan.notices.append("\(code) 原名「\(old.name)」，本次识别为「\(row.name)」。请核对代码，保存时保留原名。")
            }
            var item = old ?? HoldingState(id: row.id, name: row.name, category: .investment, balance: 0)
            if let previous = old?.checkedAt, previous > input.observedAt {
                throw HoldingsIssue("\(row.name) 已有更新的持仓核对记录，请使用最新截图。")
            }
            let changed = item.quantity != values.shares
            quantityChanges = quantityChanges || changed
            item.brokerID = brokerID
            item.broker = brokerName
            item.ticker = code
            item.kind = isETF ? .fund : .stock
            item.listedETF = isETF
            item.quantity = values.shares
            if let cost = values.cost {
                item.cost = cost
                item.status = row.totalCost.isEmpty ? "estimated" : "known"
            } else if old == nil || changed {
                item.status = "unknown"
                item.cost = 0
            }
            // 更新份额时若已有更新的行情，按该行情重新计算持仓市值。
            if let old, let fetched = old.quoteAt, fetched > input.observedAt, old.quantity > 0 {
                item.balance = try HoldingsNumber.money(Decimal(old.balance) / Decimal(old.quantity) * Decimal(values.shares))
                plan.newerPrices.append(row.name)
            } else {
                item.balance = values.value
                if changed || old?.balance != values.value {
                    item.quoteAt = nil
                    item.changePercent = 0
                }
            }
            if item != old || item.checkedAt == nil { item.checkedAt = input.observedAt }
            plan.changes.append(.init(before: old, after: item))
        }
        let securities = try HoldingsNumber.amount(input.securities)
        let total = try HoldingsNumber.amount(input.total)
        let cash = try HoldingsNumber.amount(input.money)
        let calculated = try HoldingsNumber.money(sum)
        if let securities, calculated != securities {
            throw HoldingsIssue("逐行市值合计 ¥\(HoldingsNumber.text(sum))，与证券市值不符。请补页或核对缺项。")
        }
        if let total, total + 0.004 < calculated {
            throw HoldingsIssue("证券市值超过总资产，请检查是否有重复行、单位错误或其他负债。")
        }
        if let total, let cash, abs(total - cash - calculated) > 0.004 {
            throw HoldingsIssue("证券市值与资金余额合计不等于总资产，请核对其他资产、在途资金或缺页。")
        }
        let covered = Set(plan.changes.map(\.id))
        let missing = positions.filter { !covered.contains($0.id) && ($0.shares != 0 || $0.balance != 0) }
        if !missing.isEmpty && (quantityChanges || input.cash != .none || input.bankID != nil) {
            throw HoldingsIssue("未核对到已有持仓：\(missing.map(\.name).joined(separator: "、"))。请补齐或先处理已清仓标的。")
        }
        try includeCash(input, plan: &plan, accounts: accounts, cash: cash, securities: securities,
                        total: total, quantityChanges: quantityChanges)
        for change in plan.changed {
            guard let old = change.before, let updated = old.updatedAt,
                  updated > input.observedAt, old.quoteAt == nil else { continue }
            plan.notices.append("\(old.name) 在截图时点后有过更新，请核对变动后再保存。")
        }
        return plan
    }

    private static func includeCash(_ input: HoldingsInput, plan: inout HoldingsPlan, accounts: [AssetAccount],
                                    cash: Double?, securities: Double?, total: Double?, quantityChanges: Bool) throws {
        let linked = accounts.filter {
            !$0.isArchived && $0.category == .liquid && $0.investmentAccountID == plan.brokerID &&
                ($0.investmentAccountID != nil || $0.holdingCheckedAt != nil)
        }
        func liquid(_ id: UUID) throws -> HoldingState {
            guard let found = accounts.first(where: { $0.id == id && !$0.isArchived }),
                  found.categoryRaw == AssetCategory.liquid.rawValue else {
                throw HoldingsIssue("所选资金账户不可用，请重新核对。")
            }
            return HoldingState(found)
        }
        switch input.cash {
        case .unselected:
            throw HoldingsIssue("请选择券商现金或总额的处理方式。")
        case .none:
            guard !(quantityChanges && !linked.isEmpty), input.bankID == nil else {
                throw HoldingsIssue("份额发生变化，请同时核对已关联的券商现金与资金来源。")
            }
        default:
            guard let cash else { throw HoldingsIssue("请填写资金余额，不要使用可取或可用金额。") }
            var old: HoldingState?
            switch input.cash {
            case .split(let id):
                old = try liquid(id)
                guard total != nil, securities != nil, old?.holdingReference == false else {
                    throw HoldingsIssue("拆分须核实原总额、证券市值和资金余额，已关联的券商现金不可再次拆分。")
                }
            case .existing(let id):
                old = try liquid(id)
            default: break
            }
            guard linked.allSatisfy({ $0.id == old?.id }),
                  old?.holdingReference != true || old?.brokerID == plan.brokerID else {
                throw HoldingsIssue("已有券商现金关联。请核对目标投资账户及对应的现金账户。")
            }
            guard (old?.checkedAt ?? .distantPast) <= input.observedAt else {
                throw HoldingsIssue("券商现金已有更新记录，请使用最新截图。")
            }
            var item = old ?? HoldingState(id: input.cashID, name: "\(plan.title) · 现金", category: .liquid, balance: 0)
            if case .split = input.cash { item.name = "\(plan.title) · 现金" }
            item.brokerID = plan.brokerID
            item.balance = cash
            if old != item || item.checkedAt == nil { item.checkedAt = input.observedAt }
            plan.changes.append(.init(before: old, after: item))
        }
        if let id = input.redundantTotalID {
            let old = try liquid(id)
            guard case .existing(let cashID) = input.cash, cashID != id, !old.holdingReference,
                  total != nil, securities != nil else {
                throw HoldingsIssue("另有独立现金账户时才能归档旧总额，请先补全资金与市值并确认覆盖范围。")
            }
            var retired = old
            retired.archived = true
            retired.balance = 0
            plan.changes.append(.init(before: old, after: retired))
        }
        if let id = input.bankID {
            let bank = try liquid(id)
            guard !bank.holdingReference, !plan.changes.contains(where: { $0.id == id }),
                  let transfer = try HoldingsNumber.amount(input.transfer), transfer > 0,
                  transfer <= bank.balance, quantityChanges else {
                throw HoldingsIssue("请核对未记的银证转账、银行余额和转出账户。仅在份额变动时补记。")
            }
            var after = bank
            after.balance = try HoldingsNumber.money(Decimal(bank.balance) - Decimal(transfer))
            plan.changes.append(.init(before: bank, after: after))
        }
    }
}

extension HoldingState {
    var holdingReference: Bool { brokerID != nil || checkedAt != nil }
}

extension HoldingsImport {
    /// 使用独立上下文，在同一个主线程任务中校验最新状态并批量写入。
    @discardableResult
    static func commit(_ input: HoldingsInput, expected: HoldingsPlan,
                       container: ModelContainer, now: Date = Date()) throws -> Int {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let batches = try context.fetch(FetchDescriptor<HoldingsBatch>())
        for batch in batches {
            let previous = try batch.decoded()
            if previous.requestID == input.requestID || !Set(previous.ids).isDisjoint(with: input.sourceIDs) {
                guard batch.undoneAt == nil, Set(previous.ids) == Set(input.sourceIDs) else {
                    throw HoldingsIssue("选中的部分截图已使用或已撤销，请重新选图。")
                }
                return 0
            }
        }
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let brokers = try context.fetch(FetchDescriptor<InvestmentAccount>())
        let fresh = try preview(input, accounts: accounts, brokers: brokers)
        guard expected == fresh else { throw HoldingsIssue("账户或行情已变化，请重新核对差额。") }
        guard !fresh.changed.isEmpty else { return 0 }
        for batch in batches where batch.undoneAt == nil {
            let previous = try batch.decoded()
            guard previous.brokerID == fresh.brokerID else { continue }
            if !Set(previous.fingerprints).isDisjoint(with: input.fingerprints) {
                throw HoldingsIssue("同一投资账户已用过这张截图，请核对历史批次后再提交。")
            }
            if previous.observedAt > fresh.observedAt {
                throw HoldingsIssue("此投资账户已核对过更晚的截图，请使用最新资料。")
            }
        }

        let cashChanges = fresh.changed.filter {
            $0.after.category == .liquid && ($0.after.holdingReference || $0.after.archived)
        }
        let bound = try context.fetch(FetchDescriptor<CaptureBinding>())
        let rules = try context.fetch(FetchDescriptor<RecurringRule>())
        for change in cashChanges {
            if let before = change.before, !before.holdingReference {
                guard !bound.contains(where: { $0.accountID == before.id && $0.endedAt == nil }),
                      !rules.contains(where: { $0.isEnabled && ($0.accountID == before.id ||
                          ($0.accountID == nil && $0.accountName == before.name)) }) else {
                    throw HoldingsIssue("此资金账户有关联的付款方式或周期规则，请先检查并停用。")
                }
            }
        }
        if fresh.createBroker, let id = fresh.brokerID {
            let broker = InvestmentAccount(name: fresh.brokerName, sortOrder: brokers.count)
            broker.id = id
            context.insert(broker)
        }
        for (i, change) in fresh.changed.enumerated() {
            let item = change.after
            let account: AssetAccount
            if let existing = accounts.first(where: { $0.id == item.id }) {
                guard change.before == HoldingState(existing) else { throw HoldingsIssue("账户存在冲突。") }
                account = existing
            } else {
                account = AssetAccount(
                    name: item.name, category: item.category,
                    institution: item.category == .liquid ? "证券账户" : "",
                    symbolName: item.category == .investment ? "chart.line.uptrend.xyaxis" : "building.columns.fill",
                    brandHex: item.category.defaultBrandHex, sortOrder: accounts.count + i
                )
                account.id = item.id
                context.insert(account)
            }
            item.apply(to: account, now: now)
            post(change.delta, to: account, batchID: fresh.requestID, now: now, undo: false, context: context)
        }
        let batch = try HoldingsBatch(plan: fresh, now: now)
        context.insert(batch)
        // capture 包括一次 save，与上述账户、调整流水和批次一起提交。
        try SnapshotService.capture(day: now, context: context)
        return fresh.changed.count
    }

    static func undo(_ id: UUID, container: ModelContainer, now: Date = Date()) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let batches = try context.fetch(FetchDescriptor<HoldingsBatch>())
        guard let batch = batches.first(where: { $0.id == id && $0.undoneAt == nil }) else {
            throw HoldingsIssue("该批次已撤销或不可用。")
        }
        let plan = try batch.decoded()
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let bound = try context.fetch(FetchDescriptor<CaptureBinding>())
        let rules = try context.fetch(FetchDescriptor<RecurringRule>())
        if let brokerID = plan.brokerID {
            let brokers = try context.fetch(FetchDescriptor<InvestmentAccount>())
            guard brokers.contains(where: { $0.id == brokerID && $0.name == plan.brokerName }) else {
                throw HoldingsIssue("原投资账户已改变，请先核对归属。")
            }
        }
        for change in plan.changed {
            guard let account = accounts.first(where: { $0.id == change.id }) else {
                throw HoldingsIssue("原账户已移除，无法直接撤销。")
            }
            var expected = change.after
            expected.updatedAt = batch.createdAt
            guard HoldingState(account) == expected else {
                throw HoldingsIssue("\(account.name) 此后已修改或刷新行情，请核对最新数值后手动调整。")
            }
            if change.before == nil || change.before?.name != account.name {
                guard !bound.contains(where: { $0.accountID == account.id && $0.endedAt == nil }),
                      !rules.contains(where: { $0.isEnabled && ($0.accountID == account.id ||
                          ($0.accountID == nil && $0.accountName == account.name)) }) else {
                    throw HoldingsIssue("本批条目已有新的规则或绑定，请先解除。")
                }
            }
            if let before = change.before {
                before.apply(to: account, now: now)
            } else {
                account.balance = 0
                account.shares = 0
                account.costBasis = 0
                account.isArchived = true
                account.updatedAt = now
            }
            post(-change.delta, to: account, batchID: id, now: now, undo: true, context: context)
        }
        batch.undoneAt = now
        try SnapshotService.capture(day: now, context: context)
    }

    private static func post(_ amount: Double, to account: AssetAccount, batchID: UUID, now: Date,
                             undo: Bool, context: ModelContext) {
        let delta = (amount * 100).rounded() / 100
        guard delta != 0 else { return }
        let record = BalanceRecord(account: account, delta: delta, resultingBalance: account.balance,
                                   type: .adjustment, note: undo ? "撤销持仓核对" : "持仓核对", date: now)
        record.captureEntryID = batchID
        context.insert(record)
    }
}
