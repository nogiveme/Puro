import Foundation
import SwiftData
import XCTest
@testable import Puro

@MainActor
final class BusinessLedgerTests: XCTestCase {
    private func seed(_ balance: Double) throws -> (ModelContainer, UUID) {
        let db = try ModelContainerFactory.makeInMemory()
        let cash = AssetAccount(name: "现金", category: .liquid, balance: balance)
        db.mainContext.insert(cash)
        try db.mainContext.save()
        return (db, cash.id)
    }

    private func inspect<T>(_ db: ModelContainer, _ body: (ModelContext) throws -> T) rethrows -> T {
        let context = ModelContext(db)
        return try withExtendedLifetime(context) { try body(context) }
    }

    private func draft(_ id: UUID, in db: ModelContainer) throws -> BusinessDraft {
        try inspect(db) { context in
            let item = try XCTUnwrap(context.fetch(FetchDescriptor<AssetAccount>()).first { $0.id == id })
            return BusinessDraft(category: item.category, item: item)
        }
    }

    private func event(_ action: BusinessAction, in db: ModelContainer) throws -> UUID {
        try inspect(db) { context in
            try XCTUnwrap(context.fetch(FetchDescriptor<BusinessEvent>()).first { $0.actionRaw == action.rawValue }).id
        }
    }

    private func expect(
        _ db: ModelContainer, cash: UUID, cashValue: Double, item: UUID,
        itemValue: Double, net: Double, records: Int, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        try inspect(db) { context in
            let all = try context.fetch(FetchDescriptor<AssetAccount>())
            let snapshot = try XCTUnwrap(context.fetch(FetchDescriptor<DailySnapshot>()).first)
            let cashBalance = try XCTUnwrap(all.first { $0.id == cash }?.balance)
            let itemBalance = try XCTUnwrap(all.first { $0.id == item }?.balance)
            XCTAssertEqual(cashBalance, cashValue, accuracy: 0.0001, file: file, line: line)
            XCTAssertEqual(itemBalance, itemValue, accuracy: 0.0001, file: file, line: line)
            XCTAssertEqual(snapshot.netWorth, net, accuracy: 0.0001, file: file, line: line)
            XCTAssertEqual(try context.fetch(FetchDescriptor<BalanceRecord>()).count, records, file: file, line: line)
        }
    }

    func testAmountsValidateCentsAndRejectOverflows() throws {
        XCTAssertEqual(try BusinessMovement.cents(" 500.01 "), 50_001)
        XCTAssertEqual(try BusinessMovement.cents("0.1"), 10)
        for invalid in ["", "1.222", "0.0.3", "NaN", "1e6", "-1", "999999999999999999999"] {
            XCTAssertThrowsError(try BusinessMovement.cents(invalid))
        }
        XCTAssertThrowsError(try BusinessMovement.adding(1, to: Int64.max))
        XCTAssertThrowsError(try BusinessMovement(action: .repay, outstanding: .max, principal: .max, interest: 1))
        XCTAssertThrowsError(try BusinessMovement(action: .borrow, outstanding: 0, principal: 10, interest: 1))
        XCTAssertThrowsError(try BusinessMovement(action: .collect, outstanding: 5, principal: 6))
    }

    func testAdvanceCollectionAndUndoAreAtomic() throws {
        let (db, cash) = try seed(1_000)
        var item = BusinessDraft(category: .receivable)
        item.counterparty = "小林"
        item.name = "旅行垫付"
        item.reasonKind = .advance
        item.balance = "800"
        item.sendsFunds = true
        item.cashID = cash
        try BusinessLedger.save(item, in: db)
        try expect(db, cash: cash, cashValue: 200, item: item.id, itemValue: 800, net: 1_000, records: 2)
        XCTAssertThrowsError(try BusinessLedger.save(item, in: db))
        let open = try draft(item.id, in: db)
        try BusinessLedger.settle(open, principal: 30_000, cashID: cash, in: db)
        try expect(db, cash: cash, cashValue: 500, item: item.id, itemValue: 500, net: 1_000, records: 4)
        XCTAssertThrowsError(try BusinessLedger.settle(open, principal: 30_000, cashID: cash, in: db))
        let refreshed = try draft(item.id, in: db)
        XCTAssertThrowsError(try BusinessLedger.settle(refreshed, principal: 50_001, cashID: cash, in: db))
        let opening = try event(.lend, in: db)
        XCTAssertThrowsError(try BusinessLedger.undo(opening, in: db))
        let collection = try event(.collect, in: db)
        try BusinessLedger.undo(collection, in: db)
        XCTAssertThrowsError(try BusinessLedger.undo(collection, in: db))
        try expect(db, cash: cash, cashValue: 200, item: item.id, itemValue: 800, net: 1_000, records: 6)
        try BusinessLedger.undo(opening, in: db)
        try expect(db, cash: cash, cashValue: 1_000, item: item.id, itemValue: 0, net: 1_000, records: 8)
    }

    func testBorrowInterestAndInsufficientFundsRollBackTogether() throws {
        let (db, cash) = try seed(0)
        var item = BusinessDraft(category: .liability)
        item.counterparty = "建设银行"
        item.name = "车贷"
        item.reasonKind = .autoLoan
        item.monthlyDueDay = 15
        item.balance = "2000"
        item.sendsFunds = true
        item.cashID = cash
        try BusinessLedger.save(item, in: db)
        let opened = try draft(item.id, in: db)
        XCTAssertEqual(opened.monthlyDueDay, 15)
        XCTAssertThrowsError(try BusinessLedger.settle(opened, principal: 200_000, interest: 1, cashID: cash, in: db))
        try expect(db, cash: cash, cashValue: 2_000, item: item.id, itemValue: 2_000, net: 0, records: 2)
        try BusinessLedger.settle(opened, principal: 50_000, interest: 2_000, cashID: cash, in: db)
        try expect(db, cash: cash, cashValue: 1_480, item: item.id, itemValue: 1_500, net: -20, records: 4)
        try inspect(db) { context in
            let payment = try XCTUnwrap(context.fetch(FetchDescriptor<BusinessEvent>()).first { $0.actionRaw == "repay" })
            XCTAssertEqual(payment.principalCents, 50_000)
            XCTAssertEqual(payment.interestCents, 2_000)
            let records = try context.fetch(FetchDescriptor<BalanceRecord>()).filter { $0.transferGroupID == payment.id }
            XCTAssertEqual(records.map(\.delta).sorted(), [-520, -500])
        }
        try BusinessLedger.undo(event(.repay, in: db), in: db)
        try expect(db, cash: cash, cashValue: 2_000, item: item.id, itemValue: 2_000, net: 0, records: 6)
    }

    func testOldDebtAndCorrectionsNeverPostToCash() throws {
        let (db, cash) = try seed(1_100)
        var item = BusinessDraft(category: .liability)
        item.counterparty = "招商银行"
        item.name = "信用卡欠款"
        item.reasonKind = .creditCard
        item.artworkID = "reference"
        item.productID = "version"
        item.balance = "980"
        item.cashID = cash
        try BusinessLedger.save(item, in: db)
        try expect(db, cash: cash, cashValue: 1_100, item: item.id, itemValue: 980, net: 120, records: 1)
        let saved = try draft(item.id, in: db)
        XCTAssertEqual(saved.artworkID, "reference")
        var mismatch = saved
        mismatch.counterparty = "不同银行"
        XCTAssertThrowsError(try BusinessLedger.save(mismatch, in: db))
        try BusinessLedger.settle(saved, principal: 50_000, cashID: cash, in: db)
        var edited = try draft(item.id, in: db)
        edited.balance = "460.01"
        try BusinessLedger.save(edited, in: db)
        XCTAssertThrowsError(try BusinessLedger.undo(event(.repay, in: db), in: db))
        try expect(db, cash: cash, cashValue: 600, item: item.id, itemValue: 460.01, net: 139.99, records: 4)
    }

    func testMoveKeepsIDAndValueThenDisposalCanBeReversed() throws {
        let (db, cash) = try seed(200)
        let custom = CustomAssetCategory(name: "收藏品", symbolName: "diamond")
        db.mainContext.insert(custom)
        try db.mainContext.save()
        var item = BusinessDraft(category: .fixed)
        item.name = "相机"
        item.typeName = "摄影器材"
        item.symbol = "camera"
        item.purchasePrice = "2500"
        item.balance = "1000"
        try BusinessLedger.save(item, in: db)
        try BusinessLedger.move(draft(item.id, in: db), to: custom.id, groupID: nil, in: db)
        let moved = try draft(item.id, in: db)
        XCTAssertEqual(moved.customCategoryID, custom.id)
        XCTAssertEqual(moved.purchasePrice, "2500")
        try expect(db, cash: cash, cashValue: 200, item: item.id, itemValue: 1_000, net: 1_200, records: 1)
        try BusinessLedger.settle(moved, principal: 80_000, cashID: cash, in: db)
        try expect(db, cash: cash, cashValue: 1_000, item: item.id, itemValue: 0, net: 1_000, records: 3)
        try BusinessLedger.undo(event(.sell, in: db), in: db)
        try expect(db, cash: cash, cashValue: 200, item: item.id, itemValue: 1_000, net: 1_200, records: 5)
        let restored = try draft(item.id, in: db)
        try BusinessLedger.settle(restored, principal: 0, cashID: nil, in: db)
        try expect(db, cash: cash, cashValue: 200, item: item.id, itemValue: 0, net: 200, records: 6)
    }

    func testPeerAndDateRequiredFieldsAndCrossScopeGroupValidation() throws {
        let (db, cash) = try seed(100)
        var item = BusinessDraft(category: .receivable)
        item.name = "押金"
        item.balance = "10"
        XCTAssertThrowsError(try BusinessLedger.save(item, in: db))
        item.counterparty = "小陈"
        item.occurrenceDate = Date()
        item.dueDate = Date().addingTimeInterval(-172_800)
        XCTAssertThrowsError(try BusinessLedger.save(item, in: db))
        item.dueDate = nil
        let group = AssetGroup(name: "其他", scopeKey: GroupScope(category: .fixed).key)
        db.mainContext.insert(group)
        try db.mainContext.save()
        item.groupID = group.id
        XCTAssertThrowsError(try BusinessLedger.save(item, in: db))
        item.groupID = nil
        try BusinessLedger.save(item, in: db)
        try expect(db, cash: cash, cashValue: 100, item: item.id, itemValue: 10, net: 110, records: 1)
    }

    func testSettlementFundsExcludeArchivedNonCashAndBrokerPositions() {
        let bank = AssetAccount(name: "银行卡", category: .liquid)
        XCTAssertTrue(bank.isSettlementCash)
        bank.holdingCheckedAt = Date()
        XCTAssertFalse(bank.isSettlementCash)
        bank.holdingCheckedAt = nil
        bank.investmentAccountID = UUID()
        XCTAssertFalse(bank.isSettlementCash)
        bank.investmentAccountID = nil
        bank.isArchived = true
        XCTAssertFalse(bank.isSettlementCash)
        for category in AssetCategory.allCases where category != .liquid {
            XCTAssertFalse(AssetAccount(name: "非资金", category: category).isSettlementCash)
        }
    }
}
