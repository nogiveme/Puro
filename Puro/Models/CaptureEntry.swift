import Foundation
import SwiftData

/// 已确认业务。amountCents 是整笔资金，expenseCents 仅是本人承担的部分（已退为负）。
@Model
final class CaptureEntry {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var occurredAt: Date = Date()
    var channelRaw: String = PaymentChannel.other.rawValue
    var purposeRaw: String = PaymentPurpose.expense.rawValue
    var fundingRaw: String = FundingKind.unknown.rawValue
    var bank: String = ""
    var lastFour: String = ""
    var merchant: String = ""
    var note: String = ""
    var expenseCategoryRaw: String = ""
    var multipleSources: Bool = false
    var amountCents: Int64 = 0
    var expenseCents: Int64 = 0
    var sourceID: UUID?
    var destinationID: UUID?
    var originalID: UUID?
    var outside: Bool = false
    var voidedAt: Date?

    init(id: UUID, at date: Date) {
        self.id = id
        self.createdAt = date
        self.updatedAt = date
        self.occurredAt = date
    }
}

extension CaptureEntry {
    var channel: PaymentChannel { PaymentChannel(rawValue: channelRaw) ?? .other }
    var purpose: PaymentPurpose { PaymentPurpose(rawValue: purposeRaw) ?? .expense }
    var funding: FundingKind { FundingKind(rawValue: fundingRaw) ?? .unknown }
    var isVoided: Bool { voidedAt != nil }
    var pending: Bool { !isVoided && purpose == .expense && !outside && !multipleSources && sourceID == nil }
}

/// 同一条目可接受多个渠道的明确付款描述。解绑只终止映射，不改变历史归属。
@Model
final class CaptureBinding {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var key: String = ""
    var categoryRaw: String = ""
    var createdAt: Date = Date()
    var endedAt: Date?

    init(key: String, account: AssetAccount, at date: Date) {
        self.key = key
        self.accountID = account.id
        self.categoryRaw = account.categoryRaw
        self.createdAt = date
    }
}

extension CaptureEntry {
    var scan: PaymentScan {
        PaymentScan(
            channel: channel, purpose: purpose, amountCents: amountCents, merchant: merchant,
            funding: funding, bank: bank, lastFour: lastFour, occurredAt: occurredAt, note: note,
            multipleSources: multipleSources
        )
    }
}
