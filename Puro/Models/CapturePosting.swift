import Foundation
import SwiftData

/// 一笔交易的某个账户变动。deltaCents 为账户余额的方向，负债增加同样记正数。
/// 复用手记或已校准余额时 appliedCents 为零，撤销时不能反向修改那笔旧账。
@Model
final class CapturePosting {
    var id: UUID = UUID()
    var entryID: UUID = UUID()
    var accountID: UUID = UUID()
    var categoryRaw: String = ""
    var accountName: String = ""
    var deltaCents: Int64 = 0
    var appliedCents: Int64 = 0
    var matchedRecordID: UUID?
    var recordID: UUID?
    var createdAt: Date = Date()
    var reversedAt: Date?
    var reversalRecordID: UUID?

    init(entryID: UUID, account: AssetAccount, deltaCents: Int64, at date: Date) {
        self.entryID = entryID
        self.accountID = account.id
        self.categoryRaw = account.categoryRaw
        self.accountName = account.name
        self.deltaCents = deltaCents
        self.createdAt = date
    }
}

/// 请求和业务分开保存。多次补证可以指向同一交易，撤销后也保留查重依据。
@Model
final class CaptureSubmission {
    var id: UUID = UUID()
    var entryID: UUID = UUID()
    var fingerprint: String = ""
    var eventKey: String = ""
    var committedAt: Date = Date()

    init(id: UUID, entryID: UUID, fingerprint: String, eventKey: String, at date: Date) {
        self.id = id
        self.entryID = entryID
        self.fingerprint = fingerprint
        self.eventKey = eventKey
        self.committedAt = date
    }
}
