import XCTest
import SwiftData
@testable import Puro

@MainActor
final class HoldingsCaptureTests: XCTestCase {
    func testHoldingReturnUsesCostInsteadOfDailyMove() {
        let holding = AssetAccount(name: "测试", category: .investment, balance: 90,
                                   costBasis: 100, dayChangePercent: 2)
        XCTAssertEqual(holding.holdingReturnPercent, -10)
        XCTAssertEqual(MoneyFormat.holdingReturn(holding.holdingReturnPercent), "-10.00%")
        holding.balance = 125
        XCTAssertEqual(holding.holdingReturnPercent, 25)
        holding.costStatusRaw = "unknown"
        XCTAssertNil(holding.holdingReturnPercent)
        XCTAssertEqual(MoneyFormat.holdingReturn(holding.holdingReturnPercent), "—")
        holding.costStatusRaw = "estimated"
        XCTAssertEqual(holding.holdingReturnPercent, 25)
        holding.costBasis = 0
        XCTAssertNil(holding.holdingReturnPercent)
    }

    private func example() -> HoldingsInput {
        let bank = ScannedHolding(name: "平安银行", ticker: "000001", shares: 1000, costPrice: 9.80,
                                  price: 10.50, marketValue: 10500)
        let etf = ScannedHolding(name: "沪深300ETF", ticker: "510300", shares: 2500,
                                 price: 4.60, marketValue: 11500)
        let first = PortfolioScan(holdings: [bank], cash: 3000, securitiesValue: 22000, total: 25000)
        let next = PortfolioScan(holdings: [bank, etf])
        var input = HoldingsInput(drafts: [
            CaptureDraft(fingerprint: "top", portfolio: first),
            CaptureDraft(fingerprint: "next", portfolio: next)
        ])
        input.destination = .unassigned
        input.cash = .create
        return input
    }

    func testFeederCannotMatchStockWithSameCodeDuringCapture() throws {
        var row = try XCTUnwrap(example().rows.first { $0.ticker == "000001" })
        XCTAssertNoThrow(try row.validated())
        row.name = "测试ETF联接C"
        XCTAssertThrowsError(try row.validated())
    }

    func testHoldingAliasPersistsSeparatelyFromName() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let name = "博时中债0-3年国开行债券ETF联接A"
        let holding = AssetAccount(name: name, category: .investment, subType: .fund, ticker: "012692")
        holding.investmentAlias = "国开债A"
        container.mainContext.insert(holding)
        try container.mainContext.save()
        let context = ModelContext(container)
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<AssetAccount>()).first)
        XCTAssertEqual(saved.name, name)
        XCTAssertEqual(saved.holdingDisplayName, "国开债A")
        saved.investmentAlias = nil
        XCTAssertEqual(saved.holdingDisplayName, name)
    }

    func testSplitAndRetryThenUndo() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let total = AssetAccount(name: "原证券总额", category: .liquid, balance: 25000)
        context.insert(total)
        try context.save()
        var input = example()
        input.cash = .split(total.id)
        XCTAssertEqual(input.overlapCount, 1)
        let plan = try HoldingsImport.preview(input, accounts: [total], brokers: [])
        XCTAssertEqual(plan.delta, 0)
        XCTAssertEqual(try HoldingsImport.commit(input, expected: plan, container: container), 3)
        XCTAssertEqual(try HoldingsImport.commit(input, expected: plan, container: container), 0)

        let check = ModelContext(container)
        let accounts = try check.fetch(FetchDescriptor<AssetAccount>())
        XCTAssertEqual(accounts.count, 3)
        XCTAssertEqual(accounts.first { $0.id == total.id }?.balance, 3000)
        let stock = try XCTUnwrap(accounts.first { $0.ticker == "000001" })
        XCTAssertEqual(stock.costBasis, 9800)
        XCTAssertEqual(stock.profitLoss, 700)
        let etf = try XCTUnwrap(accounts.first { $0.ticker == "510300" })
        XCTAssertFalse(etf.hasKnownCost)
        XCTAssertTrue(etf.usesExchangeQuotes)
        XCTAssertEqual(try check.fetch(FetchDescriptor<BalanceRecord>()).count, 3)

        try HoldingsImport.undo(plan.requestID, container: container)
        let restored = try ModelContext(container).fetch(FetchDescriptor<AssetAccount>()).filter { !$0.isArchived }
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.balance, 25000)
        XCTAssertEqual(restored.first?.name, "原证券总额")
        XCTAssertThrowsError(try HoldingsImport.undo(plan.requestID, container: container))
    }

    func testPortfolioTotalBelowSecuritiesIsRejectedEvenWithoutCash() throws {
        var input = example()
        input.cash = .none
        input.money = ""
        input.total = "21000"
        input.destination = .unassigned
        XCTAssertThrowsError(try HoldingsImport.preview(input, accounts: [], brokers: []))
    }

    func testMissingCodePartialPageAndBadPriceDoNotPost() throws {
        var input = example()
        input.rows[0].ticker = ""
        XCTAssertThrowsError(try HoldingsImport.preview(input, accounts: [], brokers: []))
        input.rows[0].ticker = "000001"
        input.rows[0].price = "105"
        XCTAssertThrowsError(try HoldingsImport.preview(input, accounts: [], brokers: []))
        input.rows.removeFirst()
        XCTAssertThrowsError(try HoldingsImport.preview(input, accounts: [], brokers: []))
        XCTAssertFalse(HoldingsMarket.supports("00700"))
        XCTAssertFalse(HoldingsMarket.supports("AAPL"))
    }

    func testMultiPageConflictsMustBeResolved() throws {
        var input = example()
        input.rows.append(HoldingInput(ScannedHolding(name: "平安银行", ticker: "000001",
                                                     shares: 2000, marketValue: 21000)))
        XCTAssertThrowsError(try HoldingsImport.preview(input, accounts: [], brokers: []))
    }

    func testExistingPositionsStayInTheirOwnBrokerAndAvoidDoubleCounting() throws {
        let broker = InvestmentAccount(name: "甲券商")
        let first = AssetAccount(name: "沪深300ETF", category: .investment, subType: .stock,
                                 ticker: "510300", balance: 11500, shares: 2500, investmentAccountName: "甲券商")
        let other = AssetAccount(name: "沪深300ETF", category: .investment, subType: .stock,
                                 ticker: "510300", balance: 12000, shares: 3000, investmentAccountName: "乙券商")
        let summary = AssetAccount(name: "证券总额", category: .liquid, balance: 25000)
        var input = example()
        input.destination = .existing(broker.id)
        input.cash = .split(summary.id)
        let plan = try HoldingsImport.preview(input, accounts: [summary, first, other], brokers: [broker])
        XCTAssertEqual(plan.delta, -11500)
        XCTAssertFalse(plan.changed.contains { $0.id == other.id })
        XCTAssertEqual(plan.changed.first { $0.id == first.id }?.after.kind, .fund)
    }

    func testReconciliationRequiresLinkedCashWhenQuantityChanges() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let input = example()
        let plan = try HoldingsImport.preview(input, accounts: [], brokers: [])
        try HoldingsImport.commit(input, expected: plan, container: container)
        let accounts = try ModelContext(container).fetch(FetchDescriptor<AssetAccount>())
        let cashID = try XCTUnwrap(accounts.first { $0.category == .liquid }?.id)
        var next = example()
        next.fingerprints = ["new"]
        next.rows[0].price = "10.70"
        next.rows[0].value = "10700"
        next.rows[1].shares = "2700"
        next.rows[1].value = "12420"
        next.securities = "23120"
        next.money = "2080"
        next.total = "25200"
        next.cash = .none
        XCTAssertThrowsError(try HoldingsImport.preview(next, accounts: accounts, brokers: []))
        next.cash = .existing(cashID)
        let difference = try HoldingsImport.preview(next, accounts: accounts, brokers: [])
        XCTAssertEqual(difference.delta, 200)
        XCTAssertEqual(try HoldingsImport.commit(next, expected: difference, container: container), 3)
        XCTAssertThrowsError(try HoldingsImport.undo(plan.requestID, container: container))
    }

    func testUnrecordedBankTransferAndStalePreview() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let bank = AssetAccount(name: "工资卡", category: .liquid, balance: 30000)
        context.insert(bank)
        try context.save()
        var input = example()
        input.bankID = bank.id
        input.transfer = "25000"
        let plan = try HoldingsImport.preview(input, accounts: [bank], brokers: [])
        XCTAssertEqual(plan.delta, 0)
        bank.balance = 29000
        try context.save()
        XCTAssertThrowsError(try HoldingsImport.commit(input, expected: plan, container: container))
        XCTAssertEqual(try context.fetch(FetchDescriptor<AssetAccount>()).count, 1)
        XCTAssertTrue(try context.fetch(FetchDescriptor<HoldingsBatch>()).isEmpty)
    }

    func testUnknownCostAndListedETFSurviveCSV() throws {
        let row = CSVAccountRow(name: "沪深300", category: .investment, subType: .fund, ticker: "510300",
                                balance: 11500, costStatus: "unknown", listedETF: true)
        let parsed = CSVService.parse(text: CSVFixture.make([row]))
        let account = try XCTUnwrap(CSVService.makeAccounts(from: parsed, startingOrder: 0).first)
        XCTAssertTrue(account.usesExchangeQuotes)
        XCTAssertFalse(account.hasKnownCost)
        let fund = AssetAccount(name: "场外基金", category: .investment, subType: .fund, ticker: "510300")
        XCTAssertNotEqual(account.quoteKey, fund.quoteKey)
    }

    func testBatchWithDuplicateTotalAndSeparateCash() throws {
        let cash = AssetAccount(name: "券商现金", category: .liquid, balance: 3000)
        let total = AssetAccount(name: "证券总额", category: .liquid, balance: 25000)
        var input = example()
        input.cash = .existing(cash.id)
        input.redundantTotalID = total.id
        let plan = try HoldingsImport.preview(input, accounts: [cash, total], brokers: [])
        XCTAssertEqual(plan.delta, -3000)
        XCTAssertEqual(plan.changed.first { $0.id == total.id }?.after.archived, true)
        input.redundantTotalID = cash.id
        XCTAssertThrowsError(try HoldingsImport.preview(input, accounts: [cash, total], brokers: []))
    }

    func testDifferentFileWithSameStateDoesNotAddRecords() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let input = example()
        let plan = try HoldingsImport.preview(input, accounts: [], brokers: [])
        try HoldingsImport.commit(input, expected: plan, container: container)
        let accounts = try ModelContext(container).fetch(FetchDescriptor<AssetAccount>())
        let cashID = try XCTUnwrap(accounts.first { $0.category == .liquid }?.id)
        var same = example()
        same.fingerprints = ["different-file"]
        same.cash = .existing(cashID)
        let second = try HoldingsImport.preview(same, accounts: accounts, brokers: [])
        XCTAssertTrue(second.changed.isEmpty)
        XCTAssertEqual(try HoldingsImport.commit(same, expected: second, container: container), 0)
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<HoldingsBatch>()).count, 1)
    }
}
