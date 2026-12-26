import CryptoKit
import Foundation
import SwiftData

struct PaymentRequest: Sendable {
    var id: UUID
    var scan: PaymentScan
    var fingerprint: String
    var entryID: UUID?
    var sourceID: UUID?
    var destinationID: UUID?
    var originalID: UUID?
    /// 各应收条目待增加的金额。全部垫出时，本人承担金额为零。
    var advances: [UUID: Int64] = [:]
    var covered: Set<UUID> = []
    var matches: [UUID: UUID] = [:]
    var expectedCents: [UUID: Int64] = [:]
    var expectedChanges: [UUID: Int64]?
    var expectedEntryUpdatedAt: Date?
    var evidenceChannel: PaymentChannel?
    var expenseCategory: String = ""
    var outside = false
    var remember = false
    var distinct = false

    fileprivate var eventKeyPrefix: String {
        (evidenceChannel ?? scan.channel).rawValue + (scan.purpose == .refund ? ":refund:" : ":payment:")
    }

    /// 交易号不写入正式库。即使 OCR 把消费误分为转账，也不能再次花同一笔钱。
    var eventKey: String {
        let raw = scan.transactionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        let digest = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return eventKeyPrefix + digest
    }
}

@MainActor
enum PaymentCapture {
    static func candidates(_ request: PaymentRequest, container: ModelContainer) throws -> [CaptureEntry] {
        // 候选供界面使用，不能让临时上下文结束后留下失效的 @Model。
        let context = container.mainContext
        let evidence = try context.fetch(FetchDescriptor<CaptureSubmission>())
        let entries = try context.fetch(FetchDescriptor<CaptureEntry>())
        return matchingEntries(request, entries: entries, evidence: evidence)
    }

    private static func matchingEntries(
        _ request: PaymentRequest, entries: [CaptureEntry], evidence: [CaptureSubmission]
    ) -> [CaptureEntry] {
        let key = request.eventKey
        let likely = Set(evidence.filter {
            (!key.isEmpty && $0.eventKey == key) ||
            (!request.fingerprint.isEmpty && $0.fingerprint == request.fingerprint)
        }.map(\.entryID))
        let time = request.scan.occurredAt ?? Date()
        return entries.filter {
            !$0.isVoided && $0.id != request.entryID &&
            (likely.contains($0.id) || (
                $0.amountCents == request.scan.amountCents &&
                ($0.purpose == .refund) == (request.scan.purpose == .refund) &&
                abs($0.occurredAt.timeIntervalSince(time)) <= 2 * 86_400
            ))
        }.sorted { left, right in
            if likely.contains(left.id) != likely.contains(right.id) { return likely.contains(left.id) }
            return abs(left.occurredAt.timeIntervalSince(time)) < abs(right.occurredAt.timeIntervalSince(time))
        }
    }

    /// 每次重新算一遍。预览与提交共用全部业务校验，预览始终丢弃临时写入。
    static func preview(_ request: PaymentRequest, container: ModelContainer) throws -> [UUID: Int64] {
        try process(request, container: container, preview: true).changes
    }

    @discardableResult
    static func commit(_ request: PaymentRequest, container: ModelContainer) throws -> UUID {
        try process(request, container: container, preview: false).entryID
    }

    private static func process(
        _ request: PaymentRequest, container: ModelContainer, preview: Bool
    ) throws -> (entryID: UUID, changes: [UUID: Int64]) {
        let session = try PaymentPostingSession(container: container, now: Date())
        let context = session.context
        defer { if context.hasChanges { context.rollback() } }
        let submissions = try context.fetch(FetchDescriptor<CaptureSubmission>())
        if let saved = submissions.first(where: { $0.id == request.id }) {
            return (saved.entryID, [:])
        }
        let entries = try context.fetch(FetchDescriptor<CaptureEntry>())
        let key = request.eventKey
        if !key.isEmpty, submissions.contains(where: { $0.eventKey == key && $0.entryID != request.entryID }) {
            throw PaymentValidationError("这笔交易号已有记录，请核对原单，撤销过的订单也不会重复入账")
        }
        if !request.fingerprint.isEmpty, submissions.contains(where: {
            $0.fingerprint == request.fingerprint && $0.entryID != request.entryID
        }) {
            throw PaymentValidationError("这张凭证已有记录，请核对原单")
        }
        if request.entryID == nil && !request.distinct {
            if !matchingEntries(request, entries: entries, evidence: submissions).isEmpty {
                throw PaymentValidationError("发现同金额记录，请确认是否为不同交易")
            }
        }
        let entry: CaptureEntry
        if let id = request.entryID {
            guard let existing = entries.first(where: { $0.id == id }), !existing.isVoided else {
                throw PaymentValidationError("原记录已撤销或不存在")
            }
            if let version = request.expectedEntryUpdatedAt, existing.updatedAt != version {
                throw PaymentValidationError("原记录已更改，请重新核对")
            }
            if !key.isEmpty, submissions.contains(where: {
                $0.entryID == id && $0.eventKey.hasPrefix(request.eventKeyPrefix) && $0.eventKey != key
            }) {
                throw PaymentValidationError("同一渠道的交易号不一致，请检查是否为另一笔")
            }
            guard !entries.contains(where: { $0.originalID == id && !$0.isVoided }) else {
                throw PaymentValidationError("请先核对并撤销关联的退款")
            }
            entry = existing
        } else {
            entry = CaptureEntry(id: UUID(), at: session.now)
            context.insert(entry)
        }

        let legs = try session.prepare(request, entry: entry, entries: entries)
        let related = Set(legs.map { $0.account.id }).union(
            session.postings.filter { $0.entryID == entry.id && $0.reversedAt == nil }.map(\.accountID)
        )
        let affected = session.accounts.filter { related.contains($0.id) }
        var changes: [UUID: Int64] = [:]
        for account in affected { changes[account.id] = try PaymentAmount.cents(account.balance) }
        try session.replacePostings(
            for: entry.id, with: legs, note: entry.merchant.isEmpty ? entry.note : entry.merchant,
            covered: request.covered, matches: request.matches, expected: request.expectedCents
        )
        for account in affected {
            changes[account.id] = try PaymentAmount.cents(account.balance) - (changes[account.id] ?? 0)
        }
        if request.remember { try session.remember(request) }
        if !preview {
            if let expected = request.expectedChanges, expected != changes {
                throw PaymentValidationError("本次账户变动已变化，请重新核对后确认")
            }
            context.insert(CaptureSubmission(
                id: request.id, entryID: entry.id, fingerprint: request.fingerprint, eventKey: key, at: session.now
            ))
            try session.save()
        }
        return (entry.id, changes)
    }

    static func undo(_ entryID: UUID, container: ModelContainer) throws {
        let session = try PaymentPostingSession(container: container, now: Date())
        let context = session.context
        defer { if context.hasChanges { context.rollback() } }
        let entries = try context.fetch(FetchDescriptor<CaptureEntry>())
        guard let entry = entries.first(where: { $0.id == entryID }), !entry.isVoided else { return }
        guard !entries.contains(where: { $0.originalID == entryID && !$0.isVoided }) else {
            throw PaymentValidationError("请先撤销关联的退款")
        }
        try session.replacePostings(for: entryID, with: [], note: "", covered: [], matches: [:], expected: [:])
        entry.voidedAt = session.now
        entry.updatedAt = session.now
        entry.expenseCents = 0
        try session.save()
    }
}

private extension PaymentPostingSession {
    /// SnapshotService 在更新今日快照后调用 save，一次提交同一上下文中的业务和快照。
    /// 只有无账户的纯消费路径可能提前返回，这时再保存剩余变更。
    func save() throws {
        try SnapshotService.capture(day: now, context: context)
        if context.hasChanges { try context.save() }
    }

    func prepare(
        _ request: PaymentRequest, entry: CaptureEntry, entries: [CaptureEntry]
    ) throws -> [Leg] {
        let scan = request.scan
        let amount = scan.amountCents
        guard amount > 0 else { throw LedgerError.invalidAmount }
        if (scan.multipleSources || entry.multipleSources) && (scan.purpose != .expense || request.sourceID != nil) {
            throw PaymentValidationError("暂不支持组合付款分摊。可先只记消费，暂不更新账户。")
        }
        _ = try PaymentAmount.yuan(amount)
        guard scan.lastFour.isEmpty || (scan.lastFour.count == 4 && scan.lastFour.allSatisfy(\.isNumber)) else {
            throw PaymentValidationError("请仅保留卡号末四位")
        }
        guard !request.outside || (scan.purpose == .expense && request.sourceID == nil),
              request.advances.isEmpty || scan.purpose == .advance,
              request.originalID == nil || scan.purpose == .refund else {
            throw PaymentValidationError("账户或原单与本次用途不符")
        }

        var legs: [Leg] = []
        var expense: Int64 = 0
        switch scan.purpose {
        case .expense, .advance:
            if request.sourceID != nil || scan.purpose == .advance {
                let source = try account(request.sourceID, allowed: scan.funding.allowedAccounts)
                guard scan.funding.accepts(source) else {
                    throw PaymentValidationError("实际付款方式与所选账户不符，请重新核对。")
                }
                legs.append(Leg(account: source, delta: source.category.isLiability ? amount : -amount))
            }
            expense = amount
            if scan.purpose == .advance {
                guard !request.advances.isEmpty else { throw PaymentValidationError("请添加待收款账户及金额") }
                for (id, value) in request.advances {
                    guard value > 0, value <= expense else {
                        throw PaymentValidationError("每笔待收须大于零，合计不能超过实付")
                    }
                    let receivable = try account(id, allowed: [.receivable])
                    legs.append(Leg(account: receivable, delta: value))
                    expense -= value
                }
            }
        case .transfer, .repayment, .collection, .borrow:
            let from: AssetCategory
            let to: AssetCategory
            switch scan.purpose {
            case .repayment: (from, to) = (.liquid, .liability)
            case .collection: (from, to) = (.receivable, .liquid)
            case .borrow: (from, to) = (.liability, .liquid)
            default: (from, to) = (.liquid, .liquid)
            }
            let source = try account(request.sourceID, allowed: [from])
            let destination = try account(request.destinationID, allowed: [to])
            legs.append(Leg(account: source, delta: from.isLiability ? amount : -amount))
            legs.append(Leg(account: destination, delta: to.isLiability ? -amount : amount))
        case .refund:
            guard let originalID = request.originalID, originalID != entry.id,
                  let original = entries.first(where: { $0.id == originalID && !$0.isVoided }),
                  original.purpose == .expense else {
                throw PaymentValidationError("请关联实际退款对应的原消费")
            }
            var remaining = original.expenseCents
            for refund in entries where refund.originalID == originalID && refund.id != entry.id && !refund.isVoided {
                guard refund.amountCents > 0, refund.amountCents <= remaining else {
                    throw PaymentValidationError("原交易的退款记录有冲突，请先核对")
                }
                remaining -= refund.amountCents
            }
            guard amount <= remaining else { throw PaymentValidationError("累计退款不能超过原消费实付金额") }
            // 退款可能改退其他账户，优先使用本次已核对的到账条目。
            let destination = try account(request.destinationID, allowed: [.liquid, .liability])
            legs.append(Leg(account: destination, delta: destination.category.isLiability ? -amount : amount))
            expense = -amount
        }
        entry.multipleSources = entry.multipleSources || scan.multipleSources
        if scan.purpose == .refund {
            entry.expenseCategoryRaw = entries.first { $0.id == request.originalID }?.expenseCategoryRaw ?? ""
        } else {
            entry.expenseCategoryRaw = expense > 0 ? request.expenseCategory : ""
        }
        entry.purposeRaw = scan.purpose.rawValue
        entry.channelRaw = scan.channel.rawValue
        entry.fundingRaw = scan.funding.rawValue
        entry.bank = scan.bank
        entry.lastFour = scan.lastFour
        entry.note = scan.note
        entry.merchant = scan.merchant
        entry.amountCents = amount
        entry.expenseCents = expense
        entry.sourceID = scan.purpose == .refund ? nil : request.sourceID
        entry.destinationID = [.expense, .advance].contains(scan.purpose) ? nil : request.destinationID
        entry.originalID = request.originalID
        entry.occurredAt = scan.occurredAt ?? entry.occurredAt
        entry.updatedAt = now
        entry.outside = request.outside
        return legs
    }
}

private extension FundingKind {
    var allowedAccounts: [AssetCategory] {
        switch self {
        case .credit, .huabei: [.liability]
        case .wechatBalance, .alipayBalance, .debit: [.liquid]
        case .other, .unknown: [.liquid, .liability]
        }
    }
}
