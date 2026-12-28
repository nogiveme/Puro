import XCTest
import SwiftData
@testable import Puro

/// CSV 解析与导入。
@MainActor
final class CSVServiceTests: XCTestCase {

    private var container: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.makeInMemory()
        self.container = container
        return container.mainContext
    }

    func testDecodeHandlesBOMCRLFAndQuotedFields() throws {
        let csv = "\u{FEFF}type,name,category,institution,balance\r\n"
            + "account,\"招行, \"\"工资\"\" 卡\",liquid,\"备注\n第二行\",1234.56\r\n"
            + "account,现金,liquid,,42500\r\n"
        let file = try CSVService.decode(csv)
        XCTAssertTrue(file.issues.isEmpty)
        XCTAssertEqual(file.accounts.map(\.name), ["招行, \"工资\" 卡", "现金"])
        XCTAssertEqual(file.accounts.first?.institution, "备注\n第二行")
        XCTAssertEqual(file.accounts.map(\.balance), [1_234.56, 42_500])
    }

    func testImportAccountsPersistsAndRefreshesSnapshot() throws {
        let context = try makeContext()
        let csv = """
        name,category,subType,ticker,balance,costBasis,shares,investmentAccount,archived
        导入现金,liquid,,,1000,,,,0
        导入基金,investment,fund,110011,2000,1800,500,蚂蚁财富,0
        旧卡,liquid,,,300,,,,1
        """
        let count = try CSVService.importAccounts(from: csv, context: context)
        XCTAssertEqual(count, 3)

        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        XCTAssertEqual(accounts.count, 3)
        let archived = try XCTUnwrap(accounts.first { $0.name == "旧卡" })
        XCTAssertTrue(archived.isArchived)
        let fund = try XCTUnwrap(accounts.first { $0.name == "导入基金" })
        XCTAssertEqual(fund.category, .investment)
        XCTAssertEqual(fund.subType, .fund)
        XCTAssertEqual(fund.ticker, "110011")
        XCTAssertEqual(fund.investmentAccountName, "蚂蚁财富")
        XCTAssertNotNil(fund.investmentAccountID)
        XCTAssertEqual(fund.shares, 500, accuracy: 0.001)

        let snapshot = try XCTUnwrap(try context.fetch(FetchDescriptor<DailySnapshot>()).first)
        XCTAssertEqual(snapshot.netWorth, 3_000, accuracy: 0.5)

        let records = try context.fetch(FetchDescriptor<BalanceRecord>())
        XCTAssertEqual(records.count, 3)
    }

    func testImportRejectsMissingHeader() throws {
        let context = try makeContext()
        for csv in ["", "foo,bar\n1,2"] {
            XCTAssertThrowsError(try CSVService.importAccounts(from: csv, context: context)) { error in
                XCTAssertEqual(error as? CSVError, .missingHeader)
            }
        }
    }

    func testMalformedRowsBlockImportOfValidRows() throws {
        let context = try makeContext()
        let csv = """
        name,balance,category
        好账户,100,liquid
        ,200,liquid
        负余额,-5,liquid
        坏余额,abc,liquid
        好账户2,300
        """
        let plan = try CSVService.preview(text: csv, context: context)
        XCTAssertEqual(plan.accounts.map(\.name), ["好账户", "好账户2"])
        XCTAssertEqual(plan.issues.count, 3)
        XCTAssertFalse(plan.canSave)
        XCTAssertThrowsError(try CSVService.importAccounts(from: csv, context: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssetAccount>()), 0)
    }
}
