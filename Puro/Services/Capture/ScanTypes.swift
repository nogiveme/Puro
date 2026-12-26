import Foundation

/// A draft is a proposal. It never owns a live account or changes a balance.
struct CaptureDraft: Identifiable, Codable, Sendable, Equatable {
    var id = UUID()
    var createdAt = Date()
    var fingerprint: String
    var payment: PaymentScan?
    var portfolio: PortfolioScan?
}

enum PaymentChannel: String, Codable, Sendable, CaseIterable {
    case wechat, alipay, bank, other
}

enum FundingKind: String, Codable, Sendable, CaseIterable {
    case wechatBalance, alipayBalance, debit, credit, huabei, other, unknown
}

enum PaymentPurpose: String, Codable, Sendable, CaseIterable {
    case expense, transfer, repayment, advance, collection, borrow, refund
}

struct PaymentScan: Codable, Sendable, Equatable {
    var channel: PaymentChannel = .other
    var purpose: PaymentPurpose = .expense
    var amountCents: Int64 = 0
    var merchant = ""
    var funding: FundingKind = .unknown
    var bank = ""
    var lastFour = ""
    var occurredAt: Date?
    var transactionID = ""
    var note = ""
    var warning = ""
    var multipleSources = false
}

struct PortfolioScan: Codable, Sendable, Equatable {
    var holdings: [ScannedHolding] = []
    var cash: Decimal?
    var securitiesValue: Decimal?
    var total: Decimal?
    var warning = ""
}

struct ScannedHolding: Identifiable, Codable, Sendable, Equatable {
    var id = UUID()
    var name = ""
    var ticker = ""
    var shares: Decimal?
    var costPrice: Decimal?
    var price: Decimal?
    var marketValue: Decimal?
    var warning = ""
}
