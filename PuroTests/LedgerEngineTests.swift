import XCTest
import SwiftData
@testable import Puro

/// 账本汇总、余额、转账、归档和行情写回。
@MainActor
final class LedgerEngineTests: XCTestCase {

    private var container: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.makeInMemory()
        self.container = container
        return container.mainContext
    }

    private func makeAccount(
        _ name: String,
        category: AssetCategory = .liquid,
        balance: Double
    ) -> AssetAccount {
        AssetAccount(name: name, category: category, balance: balance)
    }

    private func latestSnapshot(in context: ModelContext) throws -> DailySnapshot? {
        let descriptor = FetchDescriptor<DailySnapshot>(sortBy: [SortDescriptor(\.day)])
        return try context.fetch(descriptor).last
    }

    func testSummaryUsesAccountTotalsAndLatestTwoSnapshots() {
        let accounts = [
            makeAccount("现金", balance: 100),
            AssetAccount(name: "股票", category: .investment, balance: 160, costBasis: 100),
            AssetAccount(name: "基金", category: .investment, balance: 90, costBasis: 100),
            makeAccount("车辆", category: .fixed, balance: 80),
            makeAccount("押金", category: .receivable, balance: 20),
            makeAccount("信用卡", category: .liability, balance: 50)
        ]
        func snapshot(day: Int, worth: Double) -> DailySnapshot {
            DailySnapshot(day: Date(timeIntervalSince1970: Double(day) * 86_400),
                          netWorth: worth, totalAssets: worth, totalLiabilities: 0)
        }
        let snapshots = [snapshot(day: 3, worth: 300), snapshot(day: 1, worth: 180), snapshot(day: 2, worth: 200)]
        let summary = LedgerEngine.summary(accounts: accounts, snapshots: snapshots)

        XCTAssertEqual(summary.totalAssets, 450)
        XCTAssertEqual(summary.totalLiabilities, 50)
        XCTAssertEqual(summary.netWorth, 400)
        XCTAssertEqual(summary.investmentCost, 200)
        XCTAssertEqual(summary.investmentProfitLoss, 50)
        XCTAssertEqual(summary.dayChange, 100)
        XCTAssertEqual(summary.dayChangePercent, 50)
        XCTAssertEqual(LedgerEngine.totals(from: accounts), [
            .liquid: 100, .investment: 250, .fixed: 80, .receivable: 20, .liability: 50
        ])
    }

    func testUpdateBalanceWritesRecordAndRefreshesSnapshot() throws {
        let context = try makeContext()
        let account = makeAccount("招行", balance: 42_500)
        try LedgerEngine.createAccount(account, context: context)

        try LedgerEngine.updateBalance(
            account: account,
            to: 45_000,
            note: "月度结余",
            context: context
        )

        XCTAssertEqual(account.balance, 45_000, accuracy: 0.001)

        let records = try context.fetch(FetchDescriptor<BalanceRecord>())
        XCTAssertEqual(records.count, 2) // 初始余额 + 本次更新
        let update = try XCTUnwrap(records.first { $0.recordType == .balanceUpdate })
        XCTAssertEqual(update.delta, 2_500, accuracy: 0.001)
        XCTAssertEqual(update.note, "月度结余")

        let snapshot = try XCTUnwrap(latestSnapshot(in: context))
        XCTAssertEqual(snapshot.netWorth, 45_000, accuracy: 0.5)
    }

    func testTransferBetweenAssetsKeepsNetWorth() throws {
        let context = try makeContext()
        let from = makeAccount("A", balance: 1_000)
        let to = makeAccount("B", balance: 500)
        try LedgerEngine.createAccount(from, context: context)
        try LedgerEngine.createAccount(to, context: context)

        try LedgerEngine.transfer(from: from, to: to, amount: 200, note: "调账", context: context)

        XCTAssertEqual(from.balance, 800, accuracy: 0.001)
        XCTAssertEqual(to.balance, 700, accuracy: 0.001)

        let snapshot = try XCTUnwrap(latestSnapshot(in: context))
        XCTAssertEqual(snapshot.netWorth, 1_500, accuracy: 0.5)

        let allRecords = try context.fetch(FetchDescriptor<BalanceRecord>())
        let transfers = allRecords.filter { $0.recordType == .transfer }
        XCTAssertEqual(transfers.count, 2)
        XCTAssertNotNil(transfers.first?.transferGroupID)
        XCTAssertEqual(transfers.first?.transferGroupID, transfers.last?.transferGroupID)
    }

    func testTransferToLiabilityKeepsNetWorth() throws {
        let context = try makeContext()
        let cash = makeAccount("现金", balance: 1_000)
        let card = makeAccount("信用卡", category: .liability, balance: 300)
        try LedgerEngine.createAccount(cash, context: context)
        try LedgerEngine.createAccount(card, context: context)

        try LedgerEngine.transfer(from: cash, to: card, amount: 100, note: "还款", context: context)

        XCTAssertEqual(cash.balance, 900, accuracy: 0.001)
        XCTAssertEqual(card.balance, 200, accuracy: 0.001)

        let snapshot = try XCTUnwrap(latestSnapshot(in: context))
        XCTAssertEqual(snapshot.netWorth, 700, accuracy: 0.5)
    }

    func testTransferRejectsInsufficientFunds() throws {
        let context = try makeContext()
        let from = makeAccount("A", balance: 100)
        let to = makeAccount("B", balance: 0)
        try LedgerEngine.createAccount(from, context: context)
        try LedgerEngine.createAccount(to, context: context)

        XCTAssertThrowsError(
            try LedgerEngine.transfer(from: from, to: to, amount: 200, note: "", context: context)
        ) { error in
            XCTAssertEqual(error as? LedgerError, .insufficientFunds)
        }
        XCTAssertEqual(from.balance, 100, accuracy: 0.001)
        XCTAssertEqual(to.balance, 0, accuracy: 0.001)
    }

    func testEditingMetadataWithoutBalanceChangeWritesNoRecord() throws {
        let context = try makeContext()
        let account = makeAccount("旧名字", balance: 800)
        try LedgerEngine.createAccount(account, context: context)
        let before = try context.fetchCount(FetchDescriptor<BalanceRecord>())

        try LedgerEngine.updateAccount(
            account: account,
            name: "新名字",
            institution: "招行",
            ticker: "",
            subType: .other,
            costBasis: 0,
            shares: 0,
            newBalance: 800,
            note: "",
            context: context
        )

        let after = try context.fetchCount(FetchDescriptor<BalanceRecord>())
        XCTAssertEqual(after, before)
        XCTAssertEqual(account.name, "新名字")
        XCTAssertEqual(account.institution, "招行")
    }

    func testArchivingKeepsHistoricalSnapshots() throws {
        let context = try makeContext()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        context.insert(
            DailySnapshot(
                day: yesterday,
                netWorth: 1_500,
                totalAssets: 1_500,
                totalLiabilities: 0
            )
        )

        let fund = makeAccount("基金", category: .investment, balance: 1_000)
        fund.costBasis = 900
        let cash = makeAccount("现金", balance: 500)
        try LedgerEngine.createAccount(fund, context: context)
        try LedgerEngine.createAccount(cash, context: context)

        // 清仓后归档：净资产下降只体现在今天，历史快照不变。
        try LedgerEngine.updateBalance(account: fund, to: 0, note: "清仓", context: context)
        try LedgerEngine.archive(account: fund, context: context)

        XCTAssertTrue(fund.isArchived)

        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let snapshots = try context.fetch(FetchDescriptor<DailySnapshot>())
        let summary = LedgerEngine.summary(accounts: accounts, snapshots: snapshots)
        XCTAssertEqual(summary.netWorth, 500, accuracy: 0.5)
        XCTAssertEqual(summary.total(for: .investment), 0, accuracy: 0.5)

        let historical = try XCTUnwrap(
            snapshots.first { calendar.isDate($0.day, inSameDayAs: yesterday) }
        )
        XCTAssertEqual(historical.netWorth, 1_500, accuracy: 0.5)
    }

    func testArchivedAccountsAreExcludedFromTotals() throws {
        let context = try makeContext()
        let active = makeAccount("在用", balance: 600)
        let archived = makeAccount("旧卡", balance: 400)
        archived.isArchived = true
        try LedgerEngine.createAccount(active, context: context)
        try LedgerEngine.createAccount(archived, context: context)

        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        let totals = LedgerEngine.totals(from: accounts)
        XCTAssertEqual(totals[.liquid] ?? 0, 600, accuracy: 0.5)
    }

    // MARK: 行情写回

    func testApplyingQuotesUpdatesBalanceAndSnapshot() throws {
        let context = try makeContext()
        let account = AssetAccount(
            name: "贵州茅台",
            category: .investment,
            subType: .stock,
            ticker: "600519",
            balance: 68_400,
            costBasis: 62_000,
            shares: 40
        )
        try LedgerEngine.createAccount(account, context: context)

        let quote = QuoteResult(
            ticker: "600519",
            name: "贵州茅台",
            price: 1_600,
            previousClose: 1_580,
            changePercent: 1.27,
            sparkline: [1_500, 1_580, 1_600],
            updatedAt: Date()
        )
        try LedgerEngine.applyQuotes([account.quoteKey: quote], to: [account], context: context)

        XCTAssertEqual(account.balance, 64_000, accuracy: 0.01)
        XCTAssertEqual(account.dayChangePercent, 1.27, accuracy: 0.001)
        let snapshot = try XCTUnwrap(latestSnapshot(in: context))
        XCTAssertEqual(snapshot.netWorth, 64_000, accuracy: 0.5)
    }

    func testApplyingQuotesIgnoresNonInvestmentAccounts() throws {
        let context = try makeContext()
        let cash = makeAccount("现金", balance: 1_000)
        try LedgerEngine.createAccount(cash, context: context)

        let quote = QuoteResult(
            ticker: "",
            name: "",
            price: 2,
            previousClose: 1,
            changePercent: 1,
            sparkline: [],
            updatedAt: Date()
        )
        try LedgerEngine.applyQuotes([cash.quoteKey: quote], to: [cash], context: context)

        XCTAssertEqual(cash.balance, 1_000, accuracy: 0.001)
        XCTAssertEqual(cash.dayChangePercent, 0, accuracy: 0.001)
    }
}
