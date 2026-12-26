import XCTest
import SwiftData
@testable import Puro

@MainActor
final class CaptureIntegrationTests: XCTestCase {
    func testWeChatReceiptToRealBankBalanceAndDailySnapshot() throws {
        let book = try ModelContainerFactory.makeInMemory()
        let bank = AssetAccount(name: "工资卡", category: .liquid, institution: "招商银行", balance: 1000)
        let wallet = AssetAccount(name: "微信零钱", category: .liquid, institution: "微信零钱", balance: 60)
        book.mainContext.insert(bank)
        book.mainContext.insert(wallet)
        try book.mainContext.save()

        let lines = ["微信支付", "支付成功", "实付金额￥18.00", "商户名称晨屿便利",
                     "消费门店天河店", "商品名称早餐", "付款方式招商银行储蓄卡(2048)"]
        let boxes = lines.enumerated().map { i, line in
            CaptureBox(text: line, bounds: CGRect(x: 0, y: CGFloat(i) / 10, width: 0.9, height: 0.05))
        }
        let draft = try CaptureParser.parse(boxes, fingerprint: "wechat-receipt")
        var form = PaymentForm(draft: draft, entry: nil)
        XCTAssertNil(form.request.sourceID)
        form.request.sourceID = bank.id
        form.request.remember = true
        var request = try form.validated()
        request.expectedChanges = try PaymentCapture.preview(request, container: book)
        request.expectedCents = [bank.id: 100000]
        XCTAssertEqual(request.expectedChanges, [bank.id: -1800])
        try PaymentCapture.commit(request, container: book)
        let check = ModelContext(book)
        let accounts = try check.fetch(FetchDescriptor<AssetAccount>())
        XCTAssertEqual(accounts.first { $0.id == bank.id }?.balance, 982)
        XCTAssertEqual(accounts.first { $0.id == wallet.id }?.balance, 60)
        let entry = try XCTUnwrap(check.fetch(FetchDescriptor<CaptureEntry>()).first)
        XCTAssertEqual(entry.channel, .wechat)
        XCTAssertEqual(entry.note, "天河店 · 早餐")
        XCTAssertEqual(try check.fetch(FetchDescriptor<DailySnapshot>()).first?.netWorth, 1042)

        var next = request.scan
        next.occurredAt = Date().addingTimeInterval(1)
        XCTAssertEqual(try PaymentCapture.suggestedAccount(next, container: book), bank.id)
        let storedCard = try XCTUnwrap(accounts.first { $0.id == bank.id })
        try LedgerEngine.archive(account: storedCard, context: check)
        try LedgerEngine.unarchive(account: storedCard, context: check)
        XCTAssertNil(try PaymentCapture.suggestedAccount(next, container: book))
    }

    func testCreditAdvancePreviewCountsOnlyPersonalPart() throws {
        let book = try ModelContainerFactory.makeInMemory()
        let credit = AssetAccount(name: "信用卡", category: .liability, balance: 100)
        let due = AssetAccount(name: "待收餐费", category: .receivable, balance: 0)
        book.mainContext.insert(credit)
        book.mainContext.insert(due)
        try book.mainContext.save()
        let scan = PaymentScan(channel: .alipay, purpose: .advance, amountCents: 12000, funding: .credit)
        var form = PaymentForm(draft: CaptureDraft(fingerprint: "lunch", payment: scan), entry: nil)
        form.request.sourceID = credit.id
        form.parts = [AdvanceField(accountID: due.id, text: "80")]
        let request = try form.validated()
        let changes = try PaymentCapture.preview(request, container: book)
        let rows = try [credit, due].map { account in
            PaymentImpact(id: account.id, name: account.name, category: account.category,
                          before: try PaymentAmount.cents(account.balance), change: try XCTUnwrap(changes[account.id]))
        }
        let confirmation = PaymentConfirmation(request: request, rows: rows)
        XCTAssertEqual(confirmation.netChange, -4000)
        XCTAssertEqual(confirmation.expense, 4000)
        try PaymentCapture.commit(request, container: book)
        let check = ModelContext(book)
        XCTAssertEqual(try check.fetch(FetchDescriptor<CaptureEntry>()).first?.expenseCents, confirmation.expense)
        XCTAssertEqual(try check.fetch(FetchDescriptor<DailySnapshot>()).first?.netWorth, -140)
    }

    func testSameBalanceCalibrationProtectsLaterUndo() throws {
        let book = try ModelContainerFactory.makeInMemory()
        let wallet = AssetAccount(name: "零钱", category: .liquid, balance: 100)
        book.mainContext.insert(wallet)
        try book.mainContext.save()
        var request = PaymentRequest(id: UUID(), scan: PaymentScan(amountCents: 1800), fingerprint: "original")
        request.sourceID = wallet.id
        let id = try PaymentCapture.commit(request, container: book)
        let context = ModelContext(book)
        let account = try XCTUnwrap(context.fetch(FetchDescriptor<AssetAccount>()).first)
        try LedgerEngine.updateBalance(account: account, to: 82, note: "对账", context: context,
                                       date: Date().addingTimeInterval(1))
        try PaymentCapture.undo(id, container: book)
        XCTAssertEqual(try ModelContext(book).fetch(FetchDescriptor<AssetAccount>()).first?.balance, 82)
    }

    func testOlderQuoteCannotOverrideScreenshotAndUnknownCostIsNotProfit() throws {
        let book = try ModelContainerFactory.makeInMemory()
        let position = AssetAccount(name: "持仓", category: .investment, subType: .stock,
                                    ticker: "600000", balance: 1050, shares: 100)
        position.costStatusRaw = "unknown"
        position.holdingCheckedAt = Date()
        book.mainContext.insert(position)
        try book.mainContext.save()
        let quote = QuoteResult(ticker: position.ticker, name: position.name, price: 12,
                                previousClose: 11, changePercent: 9.09, sparkline: [],
                                updatedAt: Date().addingTimeInterval(-3600))
        try LedgerEngine.applyQuotes([position.quoteKey: quote], to: [position], context: book.mainContext)
        XCTAssertEqual(position.balance, 1050)
        XCTAssertNil(position.quoteFetchedAt)
        let summary = LedgerEngine.summary(accounts: [position], snapshots: [])
        XCTAssertEqual(summary.investmentProfitLoss, 0)
        XCTAssertEqual(summary.unknownCostCount, 1)
        XCTAssertEqual(summary.netWorth, 1050)
    }

    func testManualRepaymentAlsoRejectsOverpayment() throws {
        let book = try ModelContainerFactory.makeInMemory()
        let card = AssetAccount(name: "卡", category: .liquid, balance: 500)
        let loan = AssetAccount(name: "待还", category: .liability, balance: 90)
        XCTAssertThrowsError(try LedgerEngine.transfer(
            from: card, to: loan, amount: 100, note: "还款", context: book.mainContext
        ))
        XCTAssertEqual(card.balance, 500)
        XCTAssertEqual(loan.balance, 90)
    }
}
