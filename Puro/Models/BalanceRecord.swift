import Foundation
import SwiftData

/// 一次余额变动或复式转账的一条腿。
@Model
final class BalanceRecord {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var accountName: String = ""
    var categoryRaw: String = AssetCategory.liquid.rawValue
    var date: Date = Date()
    /// 正数表示余额增加，负数表示减少。
    var delta: Double = 0
    var resultingBalance: Double = 0
    var recordTypeRaw: String = RecordType.balanceUpdate.rawValue
    var note: String = ""
    /// 转账的两条记录共享同一个 group id。
    var transferGroupID: UUID?
    var counterpartyAccountID: UUID?
    var counterpartyName: String = ""
    /// 已确认的识别交易及其冲正。旧手记保持原样，通过 CapturePosting 关联。
    var captureEntryID: UUID?
    var reversesRecordID: UUID?

    init(
        account: AssetAccount,
        delta: Double,
        resultingBalance: Double,
        type: RecordType,
        note: String = "",
        date: Date = Date(),
        transferGroupID: UUID? = nil,
        counterparty: AssetAccount? = nil
    ) {
        self.id = UUID()
        self.accountID = account.id
        self.accountName = account.name
        self.categoryRaw = account.categoryRaw
        self.date = date
        self.delta = delta
        self.resultingBalance = resultingBalance
        self.recordTypeRaw = type.rawValue
        self.note = note
        self.transferGroupID = transferGroupID
        self.counterpartyAccountID = counterparty?.id
        self.counterpartyName = counterparty?.name ?? ""
    }
}

extension BalanceRecord {
    var recordType: RecordType {
        RecordType(rawValue: recordTypeRaw) ?? .balanceUpdate
    }

    var category: AssetCategory {
        AssetCategory(rawValue: categoryRaw) ?? .liquid
    }
}
