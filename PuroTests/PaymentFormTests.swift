import XCTest
import SwiftData
@testable import Puro

@MainActor
final class PaymentFormTests: XCTestCase {
    func testDraftPreservesStableRequestAndCents() throws {
        let draft = CaptureDraft(
            fingerprint: "image",
            payment: PaymentScan(channel: .wechat, amountCents: 1280, merchant: "  早餐 ")
        )
        let form = PaymentForm(draft: draft, entry: nil)
        let result = try form.validated()
        XCTAssertEqual(result.id, draft.id)
        XCTAssertEqual(result.scan.occurredAt, draft.createdAt)
        XCTAssertEqual(result.scan.merchant, "早餐")
        XCTAssertEqual(result.scan.amountCents, 1280)
        XCTAssertEqual(try CaptureMoney.parse("0.01"), 1)
        XCTAssertEqual(try CaptureMoney.parse(" 11.20 "), 1120)
        for invalid in ["", "-18", "0.00", "0.009", "¥18", "12,800", "1e5", "1.2.3"] {
            XCTAssertThrowsError(try CaptureMoney.parse(invalid))
        }
    }

    func testReusingPendingExpenseKeepsUserFieldsAndAddsCardEvidence() throws {
        let entry = CaptureEntry(id: UUID(), at: Date())
        entry.merchant = "我改过的店名"
        entry.amountCents = 1800
        let evidence = PaymentScan(
            channel: .wechat, amountCents: 1800, merchant: "平台名称", funding: .debit,
            bank: "招商银行", lastFour: "2048", transactionID: "000001234", note: "面包"
        )
        let draft = CaptureDraft(fingerprint: "second", payment: evidence)
        var form = PaymentForm(draft: draft, entry: nil)
        form.use(entry, postings: [])
        let result = try form.validated()
        XCTAssertEqual(result.entryID, entry.id)
        XCTAssertEqual(result.expectedEntryUpdatedAt, entry.updatedAt)
        XCTAssertEqual(result.scan.merchant, entry.merchant)
        XCTAssertEqual(result.scan.note, evidence.note)
        XCTAssertEqual(result.scan.transactionID, evidence.transactionID)
        XCTAssertEqual(result.scan.funding, .debit)
        XCTAssertEqual(result.scan.lastFour, "2048")
        XCTAssertNil(result.sourceID)
        XCTAssertFalse(result.remember)
    }

    func testChangingPurposeDiscardsUnrelatedAccountsAndCoverage() throws {
        var form = PaymentForm(draft: nil, entry: nil)
        let first = UUID()
        let second = UUID()
        form.amount = "300"
        form.request.sourceID = first
        form.request.destinationID = second
        form.request.covered = [first]
        form.request.matches = [second: UUID()]
        form.changePurpose(.advance)
        XCTAssertTrue(form.selectedIDs.isEmpty)
        XCTAssertTrue(form.request.matches.isEmpty)
        XCTAssertTrue(form.request.covered.isEmpty)
        form.parts = [
            AdvanceField(accountID: first, text: "100"),
            AdvanceField(accountID: first, text: "90")
        ]
        XCTAssertThrowsError(try form.validated())
        form.parts[1].accountID = second
        let result = try form.validated()
        XCTAssertEqual(result.advances, [first: 10000, second: 9000])
        form.changePurpose(.expense)
        XCTAssertTrue(form.parts.isEmpty)
        XCTAssertTrue(form.selectedIDs.isEmpty)
    }

    func testMerchantClassificationNeverCarriesOverFunding() throws {
        let previous = CaptureEntry(id: UUID(), at: Date())
        previous.merchant = "晨屿便利"
        previous.expenseCents = 1200
        previous.expenseCategoryRaw = "购物"
        previous.sourceID = UUID()
        let draft = CaptureDraft(fingerprint: "fresh", payment: PaymentScan(
            channel: .alipay, amountCents: 600, merchant: previous.merchant, funding: .alipayBalance
        ))
        var form = PaymentForm(draft: draft, entry: nil)
        form.suggestCategory(from: [previous])
        XCTAssertEqual(form.request.expenseCategory, "购物")
        XCTAssertNil(form.request.sourceID)
        XCTAssertEqual(form.request.scan.funding, .alipayBalance)
        previous.voidedAt = Date()
        form.suggestCategory(from: [previous])
        XCTAssertEqual(form.request.expenseCategory, "")
    }

    func testBankReceiptSupplementsWeChatWithoutReplacingChannelOrExpense() throws {
        let book = try ModelContainerFactory.makeInMemory()
        let card = AssetAccount(name: "工资卡", category: .liquid, institution: "招商银行", balance: 1000)
        book.mainContext.insert(card)
        try book.mainContext.save()
        let payment = PaymentScan(channel: .wechat, amountCents: 1800, transactionID: "WX00001")
        var first = PaymentRequest(id: UUID(), scan: payment, fingerprint: "first")
        first.expenseCategory = "餐饮"
        let id = try PaymentCapture.commit(first, container: book)
        let context = ModelContext(book)
        let old = try XCTUnwrap(context.fetch(FetchDescriptor<CaptureEntry>()).first)
        let scan = PaymentScan(channel: .bank, amountCents: 1800, funding: .debit, transactionID: "BANK00001")
        var form = PaymentForm(draft: CaptureDraft(fingerprint: "supplement", payment: scan), entry: nil)
        form.use(old, postings: [])
        form.request.sourceID = card.id
        let supplemental = try form.validated()
        XCTAssertEqual(supplemental.scan.channel, .wechat)
        XCTAssertEqual(supplemental.evidenceChannel, .bank)
        XCTAssertEqual(try PaymentCapture.commit(supplemental, container: book), id)
        let result = ModelContext(book)
        let entries = try result.fetch(FetchDescriptor<CaptureEntry>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.expenseCategoryRaw, "餐饮")
        XCTAssertEqual(entries.first?.expenseCents, 1800)
        XCTAssertEqual(try result.fetch(FetchDescriptor<AssetAccount>()).first?.balance, 982)
    }

    func testMixedPaymentCannotBeRoutedToOneCardEvenAfterReopening() throws {
        let book = try ModelContainerFactory.makeInMemory()
        let account = AssetAccount(name: "借记卡", category: .liquid, balance: 500)
        book.mainContext.insert(account)
        try book.mainContext.save()
        let scan = PaymentScan(channel: .alipay, amountCents: 3000, multipleSources: true)
        var request = PaymentRequest(id: UUID(), scan: scan, fingerprint: "mixed")
        request.sourceID = account.id
        XCTAssertThrowsError(try PaymentCapture.preview(request, container: book))
        request.sourceID = nil
        try PaymentCapture.commit(request, container: book)
        let context = ModelContext(book)
        let entry = try XCTUnwrap(context.fetch(FetchDescriptor<CaptureEntry>()).first)
        XCTAssertTrue(entry.multipleSources)
        XCTAssertFalse(entry.pending)
        var form = PaymentForm(draft: nil, entry: entry)
        form.request.scan.multipleSources = false
        form.request.sourceID = account.id
        XCTAssertThrowsError(try PaymentCapture.commit(form.validated(), container: book))
        XCTAssertEqual(try ModelContext(book).fetch(FetchDescriptor<BalanceRecord>()).count, 0)
    }

    func testExplicitBankAndWalletTypesCannotBeInterchanged() throws {
        let book = try ModelContainerFactory.makeInMemory()
        let wallet = AssetAccount(name: "日常", category: .liquid, institution: "微信零钱", balance: 60)
        let card = AssetAccount(name: "日常", category: .liquid, institution: "招商银行", balance: 1000)
        book.mainContext.insert(wallet)
        book.mainContext.insert(card)
        try book.mainContext.save()
        let scan = PaymentScan(channel: .wechat, amountCents: 1800, funding: .debit)
        var request = PaymentRequest(id: UUID(), scan: scan, fingerprint: "direct")
        request.sourceID = wallet.id
        XCTAssertThrowsError(try PaymentCapture.commit(request, container: book))
        request.sourceID = card.id
        request.scan.funding = .wechatBalance
        XCTAssertThrowsError(try PaymentCapture.commit(request, container: book))
        request.scan.funding = .debit
        XCTAssertEqual(try PaymentCapture.preview(request, container: book), [card.id: -1800])
    }
}
