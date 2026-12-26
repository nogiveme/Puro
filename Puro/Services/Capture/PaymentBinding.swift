import Foundation
import SwiftData

extension PaymentCapture {
    /// 只在用户明确同意后记住具体付款描述。仅有渠道、行名或卡尾号时不给出绑定。
    static func bindingKey(_ scan: PaymentScan) -> String? {
        guard scan.warning.isEmpty, !scan.multipleSources else { return nil }
        let channel: String
        switch scan.channel {
        case .wechat: channel = "微信支付"
        case .alipay: channel = "支付宝"
        case .bank: channel = "银行"
        case .other: return nil
        }
        switch scan.funding {
        case .wechatBalance where scan.channel == .wechat: return "微信支付 · 零钱"
        case .alipayBalance where scan.channel == .alipay: return "支付宝 · 账户余额"
        case .huabei where scan.channel == .alipay: return "支付宝 · 花呗"
        case .credit, .debit:
            let bank = scan.bank.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bank.isEmpty, bank.count <= 24, !bank.contains(where: \.isNumber),
                  scan.lastFour.count == 4, scan.lastFour.allSatisfy(\.isNumber) else { return nil }
            let type = scan.funding == .credit ? "信用卡" : "储蓄卡"
            return "\(channel) · \(bank)\(type) \(scan.lastFour)"
        default: return nil
        }
    }

    static func suggestedAccount(_ scan: PaymentScan, container: ModelContainer) throws -> UUID? {
        guard let key = bindingKey(scan) else { return nil }
        let context = ModelContext(container)
        let bindings = try context.fetch(FetchDescriptor<CaptureBinding>()).filter {
            $0.key == key && $0.endedAt == nil && (scan.occurredAt ?? Date()) >= $0.createdAt
        }
        guard bindings.count == 1, let binding = bindings.first else { return nil }
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>()).filter { $0.id == binding.accountID }
        guard accounts.count == 1, let account = accounts.first, !account.isArchived,
              account.categoryRaw == binding.categoryRaw, scan.funding.accepts(account) else { return nil }
        return account.id
    }

    static func unbind(_ bindingID: UUID, container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        if let binding = try context.fetch(FetchDescriptor<CaptureBinding>()).first(where: { $0.id == bindingID }),
           binding.endedAt == nil {
            binding.endedAt = Date()
            try context.save()
        }
    }
}

extension PaymentPostingSession {
    func remember(_ request: PaymentRequest) throws {
        guard let key = PaymentCapture.bindingKey(request.scan) else {
            throw PaymentValidationError("付款描述不完整，请取消记住此付款方式")
        }
        let id = request.scan.purpose == .refund ? request.destinationID : request.sourceID
        let credit = request.scan.funding == .credit || request.scan.funding == .huabei
        let account = try account(id, allowed: [credit ? .liability : .liquid])
        let active = try context.fetch(FetchDescriptor<CaptureBinding>()).filter {
            $0.key == key && $0.endedAt == nil
        }
        if active.count == 1, active.first?.accountID == account.id,
           active.first?.categoryRaw == account.categoryRaw { return }
        for old in active { old.endedAt = now }
        context.insert(CaptureBinding(key: key, account: account, at: now))
    }
}

extension FundingKind {
    /// 明确的资金属性只用于排除矛盾项。缺少机构资料时仍需用户自己选择账户。
    func accepts(_ account: AssetAccount) -> Bool {
        if account.category == .liquid &&
            (account.holdingCheckedAt != nil || account.investmentAccountID != nil) { return false }
        let institution = account.institution.trimmingCharacters(in: .whitespacesAndNewlines)
        let isWechat = ["微信", "微信支付", "微信零钱", "微信钱包"].contains(institution)
        let isAlipay = ["支付宝", "支付宝余额"].contains(institution)
        let isBank = institution.hasSuffix("银行") || institution.hasSuffix("农信社")
        let nonWallet = ["现金", "证券账户", "云闪付"].contains(institution)
        switch self {
        case .debit: return !isWechat && !isAlipay && !nonWallet
        case .wechatBalance: return !isAlipay && !isBank && !nonWallet
        case .alipayBalance: return !isWechat && !isBank && !nonWallet
        case .credit:
            return !isWechat && !isAlipay && institution != "花呗" &&
                (account.obligationKind == nil || account.obligationKind == "creditCard")
        case .huabei:
            return !isWechat && !isBank && (account.obligationKind == nil || account.obligationKind == "huabei")
        case .unknown, .other: return true
        }
    }
}
