import XCTest
import SwiftData
@testable import Puro

@MainActor
final class PaymentCaptureTests: XCTestCase {
    private func makeBook(_ accounts: AssetAccount...) throws -> ModelContainer {
        let container = try ModelContainerFactory.makeInMemory()
        let context = ModelContext(container)
        for account in accounts { context.insert(account) }
        try context.save()
        return container
    }

    private func rows<T: PersistentModel>(_ type: T.Type, _ book: ModelContainer) throws -> [T] {
        try ModelContext(book).fetch(FetchDescriptor<T>())
    }

    private func balance(_ account: AssetAccount, _ book: ModelContainer) throws -> Int64 {
        let result = try XCTUnwrap(rows(AssetAccount.self, book).first { $0.id == account.id })
        return try PaymentAmount.cents(result.balance)
    }

    private func payment(
        _ purpose: PaymentPurpose, _ cents: Int64, from: AssetAccount? = nil, to: AssetAccount? = nil
    ) -> PaymentRequest {
        let scan = PaymentScan(channel: .wechat, purpose: purpose, amountCents: cents, merchant: "早餐")
        var request = PaymentRequest(id: UUID(), scan: scan, fingerprint: UUID().uuidString)
        request.sourceID = from?.id
        request.destinationID = to?.id
        return request
    }

    func testFundingRoutesToExactlyOneAccountAndOnlyToday() throws {
        for funding in [FundingKind.wechatBalance, .alipayBalance, .debit, .credit, .huabei] {
            let card = AssetAccount(name: "招行", category: .liquid, balance: 1000)
            let wallet = AssetAccount(name: "钱包", category: .liquid, balance: 60)
            let credit = AssetAccount(name: "待还", category: .liability, balance: 300)
            let book = try makeBook(card, wallet, credit)
            let debt = funding == .credit || funding == .huabei
            let selected = debt ? credit : funding == .debit ? card : wallet
            var request = payment(.expense, 1280, from: selected)
            request.scan.funding = funding
            request.scan.occurredAt = Date().addingTimeInterval(-86_400)
            request.expectedChanges = try PaymentCapture.preview(request, container: book)
            XCTAssertEqual(request.expectedChanges, [selected.id: debt ? 1280 : -1280])
            XCTAssertEqual(try rows(CaptureEntry.self, book).count, 0)
            let first = try PaymentCapture.commit(request, container: book)
            XCTAssertEqual(try PaymentCapture.commit(request, container: book), first)
            XCTAssertEqual(try balance(wallet, book), selected === wallet ? 4720 : 6000)
            XCTAssertEqual(try balance(card, book), selected === card ? 98720 : 100000)
            XCTAssertEqual(try balance(credit, book), debt ? 31280 : 30000)
            XCTAssertEqual(try rows(BalanceRecord.self, book).count, 1)
            let snapshots = try rows(DailySnapshot.self, book)
            XCTAssertEqual(snapshots.count, 1)
            XCTAssertTrue(Calendar.current.isDateInToday(snapshots[0].day))
            XCTAssertEqual(snapshots[0].netWorth, 747.20, accuracy: 0.001)
        }
    }

    func testOnlyRecordThenAssociateCorrectAndUndo() throws {
        let wallet = AssetAccount(name: "零钱", category: .liquid, balance: 60)
        let card = AssetAccount(name: "招行", category: .liquid, balance: 1000)
        let book = try makeBook(wallet, card)
        let first = payment(.expense, 1800)
        let id = try PaymentCapture.commit(first, container: book)
        let pending = try XCTUnwrap(rows(CaptureEntry.self, book).first)
        XCTAssertTrue(pending.pending)
        XCTAssertEqual(try rows(BalanceRecord.self, book).count, 0)
        var link = payment(.expense, 1800, from: wallet)
        link.entryID = id
        link.expectedEntryUpdatedAt = pending.updatedAt
        try PaymentCapture.commit(link, container: book)
        XCTAssertEqual(try balance(wallet, book), 4200)
        var correction = payment(.expense, 1800, from: card)
        correction.entryID = id
        correction.expectedEntryUpdatedAt = .distantPast
        XCTAssertThrowsError(try PaymentCapture.commit(correction, container: book))
        correction.expectedEntryUpdatedAt = nil
        XCTAssertEqual(try PaymentCapture.preview(correction, container: book), [wallet.id: 1800, card.id: -1800])
        try PaymentCapture.commit(correction, container: book)
        XCTAssertEqual(try balance(wallet, book), 6000)
        XCTAssertEqual(try balance(card, book), 98200)
        XCTAssertEqual(try rows(CaptureEntry.self, book).count, 1)
        try PaymentCapture.undo(id, container: book)
        try PaymentCapture.undo(id, container: book)
        XCTAssertEqual(try balance(card, book), 100000)
        XCTAssertEqual(try rows(CaptureEntry.self, book).first?.expenseCents, 0)
        var duplicate = first
        duplicate.id = UUID()
        duplicate.distinct = true
        XCTAssertThrowsError(try PaymentCapture.commit(duplicate, container: book))
    }

    func testSameAmountNeedsDecisionAndSameReferenceCannotPostTwice() throws {
        let card = AssetAccount(name: "卡", category: .liquid, balance: 1000)
        let book = try makeBook(card)
        var first = payment(.expense, 1800, from: card)
        first.scan.transactionID = "000020001"
        let id = try PaymentCapture.commit(first, container: book)
        var another = payment(.expense, 1800, from: card)
        XCTAssertEqual(try PaymentCapture.candidates(another, container: book).first?.id, id)
        XCTAssertThrowsError(try PaymentCapture.commit(another, container: book))
        another.distinct = true
        another.scan.transactionID = first.scan.transactionID
        XCTAssertThrowsError(try PaymentCapture.commit(another, container: book))
        another.scan.transactionID = "000020002"
        try PaymentCapture.commit(another, container: book)
        XCTAssertEqual(try balance(card, book), 96400)
    }

    func testTransferCoverageIsPerSide() throws {
        for fromCovered in [false, true] {
            for toCovered in [false, true] {
                let card = AssetAccount(name: "卡", category: .liquid, balance: fromCovered ? 900 : 1000)
                let wallet = AssetAccount(name: "零钱", category: .liquid, balance: toCovered ? 120 : 20)
                let book = try makeBook(card, wallet)
                var request = payment(.transfer, 10000, from: card, to: wallet)
                if fromCovered { request.covered.insert(card.id) }
                if toCovered { request.covered.insert(wallet.id) }
                try PaymentCapture.commit(request, container: book)
                XCTAssertEqual(try balance(card, book), 90000)
                XCTAssertEqual(try balance(wallet, book), 12000)
                XCTAssertEqual(try rows(BalanceRecord.self, book).count, 2 - request.covered.count)
                XCTAssertEqual(try rows(CaptureEntry.self, book).first?.expenseCents, 0)
            }
        }
    }

    func testMatchingExistingRecordDoesNotReapplyOrReverseIt() throws {
        let card = AssetAccount(name: "卡", category: .liquid, balance: 1000)
        let book = try makeBook(card)
        let context = ModelContext(book)
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<AssetAccount>()).first)
        try LedgerEngine.updateBalance(account: saved, to: 982, note: "早餐", context: context)
        let record = try XCTUnwrap(rows(BalanceRecord.self, book).first)
        var request = payment(.expense, 1800, from: card)
        request.matches = [card.id: record.id]
        let id = try PaymentCapture.commit(request, container: book)
        XCTAssertEqual(try balance(card, book), 98200)
        var second = payment(.expense, 1800, from: card)
        second.matches = request.matches
        second.distinct = true
        XCTAssertThrowsError(try PaymentCapture.commit(second, container: book))
        try PaymentCapture.undo(id, container: book)
        XCTAssertEqual(try balance(card, book), 98200)
        XCTAssertEqual(try rows(BalanceRecord.self, book).count, 1)
    }

    func testReuseBothSidesOfAnExistingTransfer() throws {
        let bank = AssetAccount(name: "银行", category: .liquid, balance: 1000)
        let wallet = AssetAccount(name: "零钱", category: .liquid, balance: 20)
        let book = try makeBook(bank, wallet)
        let context = ModelContext(book)
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let from = try XCTUnwrap(accounts.first { $0.id == bank.id })
        let to = try XCTUnwrap(accounts.first { $0.id == wallet.id })
        try LedgerEngine.transfer(from: from, to: to, amount: 100, note: "充值", context: context)
        let records = try rows(BalanceRecord.self, book)
        var link = payment(.transfer, 10000, from: bank, to: wallet)
        link.matches[bank.id] = records.first { $0.accountID == bank.id }?.id
        XCTAssertThrowsError(try PaymentCapture.commit(link, container: book))
        link.matches[wallet.id] = records.first { $0.accountID == wallet.id }?.id
        try PaymentCapture.commit(link, container: book)
        XCTAssertEqual(try balance(bank, book), 90000)
        XCTAssertEqual(try balance(wallet, book), 12000)
        XCTAssertEqual(try rows(BalanceRecord.self, book).count, 2)
    }

    func testRefundMustBeLinkedAndCappedAndIsNotNewIncome() throws {
        let card = AssetAccount(name: "卡", category: .liquid, balance: 1000)
        let wallet = AssetAccount(name: "零钱", category: .liquid, balance: 60)
        let book = try makeBook(card, wallet)
        let id = try PaymentCapture.commit(payment(.expense, 1800, from: card), container: book)
        var refund = payment(.refund, 500, to: wallet)
        XCTAssertThrowsError(try PaymentCapture.commit(refund, container: book))
        refund.originalID = id
        let refundID = try PaymentCapture.commit(refund, container: book)
        XCTAssertEqual(try balance(card, book), 98200)
        XCTAssertEqual(try balance(wallet, book), 6500)
        XCTAssertEqual(try rows(CaptureEntry.self, book).reduce(0) { $0 + $1.expenseCents }, 1300)
        var tooMuch = payment(.refund, 1301, to: wallet)
        tooMuch.originalID = id
        XCTAssertThrowsError(try PaymentCapture.commit(tooMuch, container: book))
        XCTAssertThrowsError(try PaymentCapture.undo(id, container: book))
        try PaymentCapture.undo(refundID, container: book)
        XCTAssertEqual(try balance(wallet, book), 6000)
    }

    func testAdvanceCollectionBorrowAndRepayment() throws {
        let card = AssetAccount(name: "信用卡", category: .liability)
        let cash = AssetAccount(name: "零钱", category: .liquid)
        let first = AssetAccount(name: "甲", category: .receivable)
        let second = AssetAccount(name: "乙", category: .receivable)
        let book = try makeBook(card, cash, first, second)
        var request = payment(.advance, 30000, from: card)
        request.advances = [first.id: 10000, second.id: 10000]
        try PaymentCapture.commit(request, container: book)
        try PaymentCapture.commit(payment(.collection, 6000, from: first, to: cash), container: book)
        XCTAssertEqual(try balance(card, book), 30000)
        XCTAssertEqual(try balance(first, book), 4000)
        XCTAssertEqual(try balance(second, book), 10000)
        XCTAssertEqual(try balance(cash, book), 6000)
        try PaymentCapture.commit(payment(.borrow, 2000, from: card, to: cash), container: book)
        try PaymentCapture.commit(payment(.repayment, 4000, from: cash, to: card), container: book)
        XCTAssertEqual(try balance(card, book), 28000)
        XCTAssertEqual(try balance(cash, book), 4000)
        XCTAssertEqual(try rows(CaptureEntry.self, book).reduce(0) { $0 + $1.expenseCents }, 10000)
        XCTAssertEqual(try rows(DailySnapshot.self, book).first?.netWorth, -100)
    }

    func testIncompatibleFundingStalePreviewAndOverpaymentAreAtomic() throws {
        let card = AssetAccount(name: "信用卡", category: .liability, balance: 100)
        let cash = AssetAccount(name: "零钱", category: .liquid, balance: 300)
        let book = try makeBook(card, cash)
        var request = payment(.expense, 2000, from: cash)
        request.scan.funding = .credit
        XCTAssertThrowsError(try PaymentCapture.commit(request, container: book))
        request.scan.funding = .debit
        request.expectedCents = [cash.id: 10000]
        XCTAssertThrowsError(try PaymentCapture.commit(request, container: book))
        request.expectedCents = [:]
        request.expectedChanges = [cash.id: -3000]
        XCTAssertThrowsError(try PaymentCapture.commit(request, container: book))
        let overpayment = payment(.repayment, 12000, from: cash, to: card)
        XCTAssertThrowsError(try PaymentCapture.commit(overpayment, container: book))
        XCTAssertEqual(try balance(cash, book), 30000)
        XCTAssertEqual(try rows(CaptureEntry.self, book).count, 0)
        XCTAssertEqual(try rows(BalanceRecord.self, book).count, 0)
    }

    func testBindingRequiresSpecificDescriptionAndConsent() throws {
        let card = AssetAccount(name: "招行", category: .liquid, balance: 1000)
        let book = try makeBook(card)
        var request = payment(.expense, 1800, from: card)
        request.scan.funding = .debit
        request.scan.lastFour = "2048"
        XCTAssertNil(PaymentCapture.bindingKey(request.scan))
        request.scan.bank = "招商银行"
        request.remember = true
        try PaymentCapture.commit(request, container: book)
        XCTAssertEqual(try PaymentCapture.suggestedAccount(request.scan, container: book), card.id)
        request.scan.channel = .alipay
        XCTAssertEqual(try PaymentCapture.suggestedAccount(request.scan, container: book), nil)
        let binding = try XCTUnwrap(rows(CaptureBinding.self, book).first)
        try PaymentCapture.unbind(binding.id, container: book)
        request.scan.channel = .wechat
        XCTAssertEqual(try PaymentCapture.suggestedAccount(request.scan, container: book), nil)
    }

    func testCorrectingAnAlreadyReconciledPaymentDoesNotRefundAgain() throws {
        let wallet = AssetAccount(name: "零钱", category: .liquid, balance: 60)
        let bank = AssetAccount(name: "银行", category: .liquid, balance: 982)
        let book = try makeBook(wallet, bank)
        let id = try PaymentCapture.commit(payment(.expense, 1800, from: wallet), container: book)
        let context = ModelContext(book)
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let saved = try XCTUnwrap(accounts.first { $0.id == wallet.id })
        try LedgerEngine.updateBalance(account: saved, to: 60, note: "核对", context: context)
        var correction = payment(.expense, 1800, from: bank)
        correction.entryID = id
        correction.covered = [bank.id]
        XCTAssertEqual(try PaymentCapture.preview(correction, container: book), [wallet.id: 0, bank.id: 0])
        try PaymentCapture.commit(correction, container: book)
        XCTAssertEqual(try balance(wallet, book), 6000)
        XCTAssertEqual(try balance(bank, book), 98200)
        XCTAssertEqual(try rows(BalanceRecord.self, book).count, 2)
    }

    func testAmountCorrectionAfterCalibrationRequiresNewCoverage() throws {
        let card = AssetAccount(name: "银行", category: .liquid, balance: 1000)
        let book = try makeBook(card)
        let id = try PaymentCapture.commit(payment(.expense, 1800, from: card), container: book)
        let context = ModelContext(book)
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<AssetAccount>()).first)
        try LedgerEngine.updateBalance(account: saved, to: 965, note: "核对今日余额", context: context)

        var corrected = payment(.expense, 2000, from: card)
        corrected.entryID = id
        XCTAssertThrowsError(try PaymentCapture.preview(corrected, container: book))
        XCTAssertThrowsError(try PaymentCapture.commit(corrected, container: book))
        XCTAssertEqual(try rows(CaptureEntry.self, book).first?.expenseCents, 1800)
        corrected.covered = [card.id]
        XCTAssertEqual(try PaymentCapture.preview(corrected, container: book), [card.id: 0])
        try PaymentCapture.commit(corrected, container: book)
        XCTAssertEqual(try rows(CaptureEntry.self, book).first?.expenseCents, 2000)
        XCTAssertEqual(try rows(BalanceRecord.self, book).count, 2)
        XCTAssertEqual(try balance(card, book), 96500)
    }

    func testChangedAmountCannotReuseStaleManualMatchOrDeductOnTopOfCoverage() throws {
        for useManual in [true, false] {
            let card = AssetAccount(name: "银行", category: .liquid, balance: 1000)
            let book = try makeBook(card)
            let context = ModelContext(book)
            let saved = try XCTUnwrap(context.fetch(FetchDescriptor<AssetAccount>()).first)
            try LedgerEngine.updateBalance(account: saved, to: 982, note: "第一笔", context: context)
            try LedgerEngine.updateBalance(account: saved, to: 962, note: "第二笔", context: context)
            let records = try rows(BalanceRecord.self, book)
            let oldID = try XCTUnwrap(records.first { $0.delta == -18 }?.id)
            let newID = try XCTUnwrap(records.first { $0.delta == -20 }?.id)
            var original = payment(.expense, 1800, from: card)
            if useManual {
                original.matches = [card.id: oldID]
            } else {
                original.covered = [card.id]
            }
            let id = try PaymentCapture.commit(original, container: book)
            var correction = payment(.expense, 2000, from: card)
            correction.entryID = id
            XCTAssertThrowsError(try PaymentCapture.commit(correction, container: book))
            correction.matches = [card.id: oldID]
            XCTAssertThrowsError(try PaymentCapture.commit(correction, container: book))
            correction.matches = [card.id: newID]
            try PaymentCapture.commit(correction, container: book)
            let active = try rows(CapturePosting.self, book).filter { $0.reversedAt == nil }
            XCTAssertEqual(active.count, 1)
            XCTAssertEqual(active.first?.matchedRecordID, newID)
            XCTAssertEqual(try balance(card, book), 96200)
            XCTAssertEqual(try rows(BalanceRecord.self, book).count, 2)
        }
    }

    func testChangingPostedAmountWithoutCalibrationOnlyAppliesDifference() throws {
        let account = AssetAccount(name: "银行", category: .liquid, balance: 1000)
        let book = try makeBook(account)
        var correction = payment(.expense, 2000, from: account)
        correction.entryID = try PaymentCapture.commit(payment(.expense, 1800, from: account), container: book)
        XCTAssertEqual(try PaymentCapture.preview(correction, container: book), [account.id: -200])
        try PaymentCapture.commit(correction, container: book)
        XCTAssertEqual(try balance(account, book), 98000)
    }

    func testReclassifyExpenseAsAdvanceOnlyAddsReceivable() throws {
        let card = AssetAccount(name: "信用卡", category: .liability)
        let friend = AssetAccount(name: "待收", category: .receivable)
        let book = try makeBook(card, friend)
        let id = try PaymentCapture.commit(payment(.expense, 30000, from: card), container: book)
        var split = payment(.advance, 30000, from: card)
        split.entryID = id
        split.advances = [friend.id: 10000]
        try PaymentCapture.commit(split, container: book)
        XCTAssertEqual(try balance(card, book), 30000)
        XCTAssertEqual(try balance(friend, book), 10000)
        XCTAssertEqual(try rows(CaptureEntry.self, book).first?.expenseCents, 20000)
        XCTAssertEqual(try rows(BalanceRecord.self, book).count, 2)
    }
}
