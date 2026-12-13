import XCTest
import SwiftData
@testable import Puro

/// Phase 4：CSV 编解码与导入。
@MainActor
final class CSVServiceTests: XCTestCase {

    private var container: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.makeInMemory()
        self.container = container
        return container.mainContext
    }

    func testExportStartsWithBOMAndHeader() {
        let csv = CSVService.exportRows([
            CSVAccountRow(name: "招行", category: .liquid, balance: 42_500)
        ])
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}"))
        XCTAssertTrue(csv.contains("type,name,category,subType,ticker,institution,balance"))
        XCTAssertTrue(csv.contains("account,招行,liquid"))
    }

    func testCodecRoundTripEscapesSpecialCharacters() {
        let row = CSVAccountRow(
            name: "招行, \"工资\" 卡",
            institution: "备注\n第二行",
            balance: 1_234.56
        )
        let csv = CSVService.exportRows([row])
        let parsed = CSVService.parse(text: csv)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed.first?.name, row.name)
        XCTAssertEqual(parsed.first?.institution, row.institution)
        XCTAssertEqual(parsed.first?.balance ?? 0, 1_234.56, accuracy: 0.001)
    }

    func testParseHandlesCRLFAndQuotedNewlines() {
        let csv = "\u{FEFF}type,name,category,balance\r\n"
            + "account,\"A,B\",liquid,100\r\n"
            + "account,\"line1\nline2\",liquid,200\r\n"
        let rows = CSVService.parse(text: csv)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].name, "A,B")
        XCTAssertEqual(rows[1].name, "line1\nline2")
    }

    func testImportAccountsPersistsAndRefreshesSnapshot() throws {
        let context = try makeContext()
        let csv = CSVService.exportRows([
            CSVAccountRow(name: "导入现金", category: .liquid, balance: 1_000),
            CSVAccountRow(
                name: "导入基金",
                category: .investment,
                subType: .fund,
                ticker: "110011",
                balance: 2_000,
                costBasis: 1_800,
                shares: 500
            ),
        ])

        let count = try CSVService.importAccounts(from: csv, context: context)
        XCTAssertEqual(count, 2)

        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        XCTAssertEqual(accounts.count, 2)
        let fund = try XCTUnwrap(accounts.first { $0.name == "导入基金" })
        XCTAssertEqual(fund.category, .investment)
        XCTAssertEqual(fund.subType, .fund)
        XCTAssertEqual(fund.ticker, "110011")
        XCTAssertEqual(fund.shares, 500, accuracy: 0.001)

        let snapshot = try XCTUnwrap(try context.fetch(FetchDescriptor<DailySnapshot>()).first)
        XCTAssertEqual(snapshot.netWorth, 3_000, accuracy: 0.5)

        let records = try context.fetch(FetchDescriptor<BalanceRecord>())
        XCTAssertEqual(records.count, 2)
    }

    func testImportRejectsMissingHeader() throws {
        let context = try makeContext()
        XCTAssertThrowsError(
            try CSVService.importAccounts(from: "foo,bar\n1,2", context: context)
        ) { error in
            XCTAssertEqual(error as? CSVError, .missingHeader)
        }
    }

    func testParseSkipsMalformedRows() {
        let csv = """
        name,balance,category
        好账户,100,liquid
        ,200,liquid
        负余额,-5,liquid
        坏余额,abc,liquid
        好账户2,300
        """
        let rows = CSVService.parse(text: csv)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map(\.name), ["好账户", "好账户2"])
    }

    func testNumberFormatting() {
        let csv = CSVService.exportRows([
            CSVAccountRow(name: "整数", balance: 42_500),
            CSVAccountRow(name: "小数", balance: 12.34),
        ])
        XCTAssertTrue(csv.contains("42500"))
        XCTAssertTrue(csv.contains("12.34"))
    }

    func testArchivedFlagRoundTrips() {
        let csv = CSVService.exportRows([
            CSVAccountRow(name: "旧卡", category: .liquid, balance: 0, isArchived: true)
        ])
        let parsed = CSVService.parse(text: csv)
        XCTAssertEqual(parsed.first?.isArchived, true)
        XCTAssertEqual(parsed.first?.name, "旧卡")
    }

    func testEmptyTextParsesToNoRows() {
        XCTAssertTrue(CSVCodec.parse(text: "").isEmpty)
        XCTAssertTrue(CSVService.parse(text: "").isEmpty)
        XCTAssertFalse(CSVService.hasValidHeader(""))
    }

    func testInvestmentAccountColumnRoundTrips() {
        let csv = CSVService.exportRows([
            CSVAccountRow(
                name: "贵州茅台",
                category: .investment,
                subType: .stock,
                balance: 100,
                investmentAccountName: "华泰证券"
            )
        ])
        let parsed = CSVService.parse(text: csv)
        XCTAssertEqual(parsed.first?.investmentAccountName, "华泰证券")
        XCTAssertEqual(parsed.first?.subType, .stock)
    }
}
