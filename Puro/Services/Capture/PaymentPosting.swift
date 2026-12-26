import Foundation
import SwiftData

struct PaymentValidationError: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

/// SwiftData 保留旧版 Double 余额。计算和核对一律以分进行，写回前检查能否还原。
enum PaymentAmount {
    static func cents(_ value: Double) throws -> Int64 {
        let scaled = value * 100
        guard let result = Int64(exactly: scaled.rounded()),
              abs(scaled - scaled.rounded()) < 0.001 else {
            throw PaymentValidationError("余额无法准确换算到分，请先核对账户")
        }
        return result
    }

    static func yuan(_ value: Int64) throws -> Double {
        let result = Double(value) / 100
        guard try cents(result) == value else {
            throw PaymentValidationError("金额超出可以准确记账的范围")
        }
        return result
    }
}

/// 每次确认新建一个上下文。不触发主界面的周期规则，不提交用户尚在编辑的其他内容。
@MainActor
final class PaymentPostingSession {
    let context: ModelContext
    let now: Date
    let accounts: [AssetAccount]
    let postings: [CapturePosting]
    let records: [BalanceRecord]

    init(container: ModelContainer, now: Date) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        self.context = context
        self.now = now
        self.accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        self.postings = try context.fetch(FetchDescriptor<CapturePosting>())
        self.records = try context.fetch(FetchDescriptor<BalanceRecord>())
    }

    func account(_ id: UUID?, allowed: [AssetCategory]) throws -> AssetAccount {
        guard let id else { throw PaymentValidationError("请选择本次实际变动的账户") }
        let candidates = accounts.filter { $0.id == id }
        guard candidates.count == 1, let account = candidates.first, !account.isArchived,
              let category = AssetCategory(rawValue: account.categoryRaw), allowed.contains(category) else {
            throw PaymentValidationError("账户已归档、缺失或类型不符，请重新选择")
        }
        return account
    }

    /// 只能由用户明确选中既有流水。相同的金额、时间和商户本身不构成匹配。
    func verifyManualRecord(_ id: UUID, account: AssetAccount, delta: Int64) throws {
        guard let record = records.first(where: { $0.id == id }),
              record.accountID == account.id, record.categoryRaw == account.categoryRaw,
              record.captureEntryID == nil, record.recordType != .adjustment,
              record.reversesRecordID == nil, !records.contains(where: { $0.reversesRecordID == id }),
              try PaymentAmount.cents(record.delta) == delta,
              !postings.contains(where: { $0.matchedRecordID == id && $0.reversedAt == nil }) else {
            throw PaymentValidationError("所选流水已关联，或账户、金额、方向不符")
        }
    }

    func write(
        account: AssetAccount, delta: Int64, entryID: UUID, note: String,
        groupID: UUID? = nil, counterparty: AssetAccount? = nil, reversing: UUID? = nil
    ) throws -> UUID {
        let before = try PaymentAmount.cents(account.balance)
        let (after, overflow) = before.addingReportingOverflow(delta)
        guard !overflow, before >= 0, after >= 0 else {
            switch account.category {
            case .liability: throw PaymentValidationError("超过当前待还，请先核对超额部分")
            case .receivable: throw PaymentValidationError("超过当前待收，请先核对超额部分")
            default: throw LedgerError.insufficientFunds
            }
        }
        let newBalance = try PaymentAmount.yuan(after)
        let record = BalanceRecord(
            account: account, delta: try PaymentAmount.yuan(delta),
            resultingBalance: newBalance, type: groupID == nil ? .balanceUpdate : .transfer,
            note: note, date: now, transferGroupID: groupID, counterparty: counterparty
        )
        account.balance = newBalance
        account.updatedAt = now
        record.captureEntryID = entryID
        record.reversesRecordID = reversing
        context.insert(record)
        return record.id
    }
}

extension PaymentPostingSession {
    struct Leg {
        let account: AssetAccount
        let delta: Int64
    }

    /// 以账户为单位复用未改变的腿。例如普通消费补录垫付时，只增加应收，不重扣信用卡。
    func replacePostings(
        for entryID: UUID, with legs: [Leg], note: String,
        covered: Set<UUID>, matches: [UUID: UUID], expected: [UUID: Int64]
    ) throws {
        let accountIDs = Set(legs.map { $0.account.id })
        guard accountIDs.count == legs.count else { throw LedgerError.sameAccount }
        guard Set(matches.keys).isSubset(of: accountIDs),
              Set(matches.keys).isDisjoint(with: covered) else {
            throw PaymentValidationError("已核对余额和复用流水不能重复指定，请检查账户")
        }
        // 旧转账本身已更新两个账户。只复用一边、再写另一边会把入账或扣款重复一次。
        for id in matches.values {
            guard let record = records.first(where: { $0.id == id }), record.recordType == .transfer else { continue }
            guard let group = record.transferGroupID, let other = record.counterpartyAccountID,
                  let otherID = matches[other], otherID != id,
                  records.contains(where: { $0.id == otherID && $0.transferGroupID == group }) else {
                throw PaymentValidationError("这条转账已经更新两个账户，请为两边选择同一组原流水")
            }
        }
        let active = postings.filter { $0.entryID == entryID && $0.reversedAt == nil }
        let related = accountIDs.union(active.map(\.accountID))
        guard covered.isSubset(of: related) else { throw PaymentValidationError("请重新核对已包含本次变动的账户") }
        for account in accounts where related.contains(account.id) {
            if let amount = expected[account.id], try PaymentAmount.cents(account.balance) != amount {
                throw PaymentValidationError("核对期间账户余额已变，请重新检查")
            }
        }

        var retained = Set<UUID>()
        for old in active {
            if legs.contains(where: { $0.account.id == old.accountID && $0.delta == old.deltaCents }) {
                if let match = matches[old.accountID], match != old.matchedRecordID {
                    throw PaymentValidationError("该账户已有对应变动，请核对原记录")
                }
                retained.insert(old.accountID)
                continue
            }
            // 手记、已包含的余额、后续人工校准都不能由本次更正冲销。
            // 同一账户若仍要记一笔不同金额，必须核实新金额已在哪儿体现。
            let recalibrated = records.contains {
                $0.accountID == old.accountID && $0.date > old.createdAt &&
                $0.captureEntryID == nil && $0.recordType == .balanceUpdate
            }
            if old.appliedCents == 0 || recalibrated, accountIDs.contains(old.accountID),
               !covered.contains(old.accountID), matches[old.accountID] == nil {
                throw PaymentValidationError("该账户已核对过原金额。请核实最新余额后选择「余额已包含」，或关联与新金额一致的流水")
            }
            if old.appliedCents != 0 {
                let account = try account(old.accountID, allowed: [.liquid, .liability, .receivable])
                guard account.categoryRaw == old.categoryRaw else {
                    throw PaymentValidationError("原账户类型已变化，请重新核对")
                }
                if !recalibrated && !covered.contains(old.accountID) {
                    old.reversalRecordID = try write(
                        account: account, delta: -old.appliedCents, entryID: entryID,
                        note: "撤销原变动", reversing: old.recordID
                    )
                }
            }
            old.reversedAt = now
        }

        let groupID = legs.count > 1 ? UUID() : nil
        for leg in legs where !retained.contains(leg.account.id) {
            let posting = CapturePosting(entryID: entryID, account: leg.account, deltaCents: leg.delta, at: now)
            if let match = matches[leg.account.id] {
                try verifyManualRecord(match, account: leg.account, delta: leg.delta)
                posting.matchedRecordID = match
            } else if !covered.contains(leg.account.id) {
                let counterparty = legs.count == 2 ? legs.first { $0.account.id != leg.account.id }?.account : nil
                posting.recordID = try write(
                    account: leg.account, delta: leg.delta, entryID: entryID,
                    note: note, groupID: groupID, counterparty: counterparty
                )
                posting.appliedCents = leg.delta
            }
            context.insert(posting)
        }
    }
}
