import Foundation

extension PaymentChannel {
    var label: String {
        switch self {
        case .wechat: "微信支付"
        case .alipay: "支付宝"
        case .bank: "银行"
        case .other: "其他"
        }
    }
}

extension FundingKind {
    var label: String {
        switch self {
        case .wechatBalance: "微信零钱"
        case .alipayBalance: "支付宝余额"
        case .debit: "储蓄卡"
        case .credit: "信用卡"
        case .huabei: "花呗"
        case .other: "其他"
        case .unknown: "未显示"
        }
    }
}

extension PaymentPurpose {
    var label: String {
        switch self {
        case .expense: "个人消费"
        case .transfer: "本人账户互转"
        case .repayment: "还款本金"
        case .advance: "垫付或借出"
        case .collection: "收回应收款"
        case .borrow: "收到借款"
        case .refund: "消费退款"
        }
    }

    var symbol: String {
        switch self {
        case .expense: "basket"
        case .transfer: "arrow.left.arrow.right"
        case .repayment: "creditcard"
        case .advance: "person.2"
        case .collection: "arrow.down.left"
        case .borrow: "banknote"
        case .refund: "arrow.uturn.left"
        }
    }
}

enum CaptureMoney {
    static func format(_ cents: Int64, signed: Bool = false) -> String {
        MoneyFormat.currency(Double(cents) / 100, signed: signed, decimals: cents % 100 != 0)
    }

    static func parse(_ text: String) throws -> Int64 {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^[0-9]{1,11}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
              amount > 0 else { throw PaymentValidationError("请填写大于零的人民币金额，最多保留两位小数") }
        return NSDecimalNumber(decimal: amount * 100).int64Value
    }
}

struct AdvanceField: Identifiable {
    let id = UUID()
    var accountID: UUID?
    var text = ""
}

/// Only the user's explicit selection (or an exact saved binding) identifies a funding account.
struct PaymentForm {
    var request: PaymentRequest
    var amount: String
    var parts: [AdvanceField] = []

    init(draft: CaptureDraft?, entry: CaptureEntry?) {
        var scan = entry?.scan ?? draft?.payment ?? PaymentScan()
        scan.occurredAt = scan.occurredAt ?? draft?.createdAt ?? Date()
        request = PaymentRequest(id: draft?.id ?? UUID(), scan: scan, fingerprint: draft?.fingerprint ?? "")
        request.evidenceChannel = draft?.payment?.channel
        amount = scan.amountCents > 0 ? MoneyFormat.editableNumber(Double(scan.amountCents) / 100) : ""
        if let entry { use(entry, postings: []) }
    }

    mutating func use(_ entry: CaptureEntry, postings: [CapturePosting]) {
        let evidence = request.scan
        request.entryID = entry.id
        request.expectedEntryUpdatedAt = entry.updatedAt
        request.scan = entry.scan
        request.expenseCategory = entry.expenseCategoryRaw
        request.scan.multipleSources = entry.multipleSources || evidence.multipleSources
        request.scan.transactionID = evidence.transactionID
        request.scan.warning = evidence.warning
        if entry.merchant.isEmpty { request.scan.merchant = evidence.merchant }
        if entry.note.isEmpty { request.scan.note = evidence.note }
        if entry.pending && evidence.funding != .unknown {
            request.scan.funding = evidence.funding
            request.scan.bank = evidence.bank
            request.scan.lastFour = evidence.lastFour
            if entry.channel == .other { request.scan.channel = evidence.channel }
        }
        amount = MoneyFormat.editableNumber(Double(entry.amountCents) / 100)
        request.sourceID = entry.sourceID
        request.destinationID = entry.destinationID
        request.outside = entry.outside
        request.originalID = entry.originalID
        request.remember = false
        request.distinct = false
        request.covered = []
        request.matches = [:]
        parts = []
        for posting in postings where posting.entryID == entry.id && posting.reversedAt == nil {
            if entry.purpose == .advance && posting.categoryRaw == AssetCategory.receivable.rawValue {
                parts.append(AdvanceField(accountID: posting.accountID,
                                          text: MoneyFormat.editableNumber(Double(posting.deltaCents) / 100)))
            }
            if let id = posting.matchedRecordID {
                request.matches[posting.accountID] = id
            } else if posting.appliedCents == 0 {
                request.covered.insert(posting.accountID)
            }
        }
    }

    var selectedIDs: Set<UUID> {
        Set([request.sourceID, request.destinationID].compactMap { $0 } + parts.compactMap(\.accountID))
    }

    static let expenseCategories = ["餐饮", "购物", "出行", "居家", "娱乐", "医疗", "教育", "人情", "其他"]

    /// Only reuse the latest confirmed classification. A store never implies a payment account.
    mutating func suggestCategory(from entries: [CaptureEntry]) {
        guard request.entryID == nil else { return }
        let name = request.scan.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { request.expenseCategory = ""; return }
        request.expenseCategory = entries.lazy.filter {
            !$0.isVoided && $0.merchant == name && $0.expenseCents > 0
        }.max { $0.updatedAt < $1.updatedAt }?.expenseCategoryRaw ?? ""
    }

    mutating func changePurpose(_ purpose: PaymentPurpose) {
        request.scan.purpose = purpose
        request.sourceID = nil
        request.destinationID = nil
        request.originalID = nil
        request.covered = []
        request.matches = [:]
        request.remember = false
        request.outside = false
        parts = purpose == .advance ? [AdvanceField()] : []
    }

    func validated() throws -> PaymentRequest {
        var result = request
        result.scan.amountCents = try CaptureMoney.parse(amount)
        result.scan.merchant = result.scan.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        result.covered.formIntersection(selectedIDs)
        result.matches = result.matches.filter { selectedIDs.contains($0.key) }
        if result.scan.purpose == .advance {
            for part in parts {
                guard let id = part.accountID, result.advances[id] == nil else {
                    throw PaymentValidationError("每一行请选择不同的应收款")
                }
                result.advances[id] = try CaptureMoney.parse(part.text)
            }
        }
        return result
    }
}
