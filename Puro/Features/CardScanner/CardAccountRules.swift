import Foundation
import SwiftData

enum WalletTemplateKind: String, CaseIterable, Sendable {
    case wechat, alipay, cash, unionPay

    init?(institution: String) {
        switch institution.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "微信零钱", "微信支付", "微信", "微信钱包": self = .wechat
        case "支付宝余额", "支付宝": self = .alipay
        case "现金": self = .cash
        case "云闪付": self = .unionPay
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .wechat: "微信支付"
        case .alipay: "支付宝"
        case .cash: "随身现金"
        case .unionPay: "云闪付"
        }
    }

    var institution: String {
        switch self {
        case .wechat: "微信零钱"
        case .alipay: "支付宝"
        case .cash: "现金"
        case .unionPay: "云闪付"
        }
    }

    var caption: String {
        switch self {
        case .wechat: "WECHAT PAY"
        case .alipay: "ALIPAY"
        case .cash: "CASH"
        case .unionPay: "UNIONPAY"
        }
    }
}

enum WalletSection: String, Identifiable, CaseIterable {
    case debit = "银行卡"
    case virtual = "电子钱包"
    case credit = "信用卡"
    var id: Self { self }
    var scope: GroupScope { GroupScope(category: self == .credit ? .liability : .liquid) }
    var cardKind: CardKind? {
        switch self {
        case .debit: .debit
        case .credit: .credit
        case .virtual: nil
        }
    }

    func contains(_ account: AssetAccount) -> Bool {
        guard !account.isArchived else { return false }
        switch self {
        case .virtual:
            return account.categoryRaw == AssetCategory.liquid.rawValue &&
              !CardAccountRules.isBrokerCash(account) && WalletTemplateKind(institution: account.institution) != nil
        case .credit:
            return account.categoryRaw == AssetCategory.liability.rawValue && CardAccountRules.supportsArtwork(account)
        case .debit:
            return account.categoryRaw == AssetCategory.liquid.rawValue &&
              !WalletSection.virtual.contains(account)
        }
    }
}

enum CardAccountRules {
    static func isBank(institution: String) -> Bool {
        let name = CardIssuer.normalized(institution)
        return name.hasSuffix("银行") || name.hasSuffix("农信社") || name.hasSuffix("信用社") ||
            name.hasSuffix("农商行") || name.lowercased().contains("bank")
    }

    static func isBrokerCash(_ account: AssetAccount) -> Bool {
        !account.isArchived && account.categoryRaw == AssetCategory.liquid.rawValue && !account.isSettlementCash
    }

    static func supportsArtwork(_ account: AssetAccount) -> Bool {
        guard !account.isArchived else { return false }
        if account.categoryRaw == AssetCategory.liability.rawValue {
            return account.obligationKind == "creditCard"
        }
        guard account.isSettlementCash, WalletTemplateKind(institution: account.institution) == nil else { return false }
        return isBank(institution: account.institution) || account.cardSource == "catalog"
    }

    static func issuer(of account: AssetAccount) -> String {
        if account.categoryRaw == AssetCategory.liability.rawValue,
           let name = account.counterparty, !name.isEmpty { return name }
        return account.institution
    }
}

struct CardArtworkVersion: Equatable, Sendable {
    let id: UUID
    let updatedAt: Date
    let category: String
    let issuer: String
    let artworkID: String?
    let productID: String?
    let source: String?

    init(account: AssetAccount) {
        id = account.id
        updatedAt = account.updatedAt
        category = account.categoryRaw
        issuer = CardAccountRules.issuer(of: account)
        artworkID = account.artworkID
        productID = account.productID
        source = account.cardSource
    }

    enum Failure: LocalizedError {
        case changed, mismatch

        var errorDescription: String? {
            switch self {
            case .changed: "原条目已发生变化，请重新打开核对。"
            case .mismatch: "卡面与原条目的发卡行或类型不一致，未更改原卡面。"
            }
        }
    }

    /// Deliberately does not call LedgerEngine.updateAccount. An art-only edit
    /// must neither invalidate payment bindings nor generate a ledger posting.
    @MainActor
    func save(_ selection: CardSelection?, in container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let identifier = id
        let rows = try context.fetch(FetchDescriptor<AssetAccount>(predicate: #Predicate {
            $0.id == identifier
        }))
        guard rows.count == 1, let current = rows.first, CardAccountRules.supportsArtwork(current),
              self == Self(account: current) else { throw Failure.changed }
        if let selection {
            let purpose = CardPurpose(issuer: issuer, expected: current.category)
            guard !selection.artworkID.isEmpty, purpose.check(selection) == .accept else { throw Failure.mismatch }
        }
        current.artworkID = selection?.artworkID
        current.productID = selection?.productID
        current.cardSource = selection == nil ? nil : "catalog"
        try context.save()
    }
}
