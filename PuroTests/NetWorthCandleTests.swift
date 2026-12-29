import XCTest
import SwiftData
@testable import Puro

@MainActor
final class NetWorthCandleTests: XCTestCase {
    func testRepeatedCapturePreservesExtremesAndOpeningBreakdown() throws {
        let store = try ModelContainerFactory.makeInMemory()
        let context = store.mainContext
        let cash = AssetAccount(name: "现金", category: .liquid, balance: 100)
        let debt = AssetAccount(name: "贷款", category: .liability, balance: 20)
        context.insert(cash)
        context.insert(debt)
        let today = Date()
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: today))
        try SnapshotService.capture(day: yesterday, context: context)
        for balance in [140.0, 60, 90] {
            cash.balance = balance
            try SnapshotService.capture(day: today, context: context)
        }
        debt.balance = 5
        try SnapshotService.capture(day: today, context: context)
        let snapshots = try context.fetch(FetchDescriptor<DailySnapshot>(sortBy: [SortDescriptor(\.day)]))
        XCTAssertEqual(snapshots.count, 2)
        let bar = try XCTUnwrap(NetWorthCandle.series(snapshots, period: .day).last)
        XCTAssertEqual(bar.opening, 80)
        XCTAssertEqual(bar.high, 120)
        XCTAssertEqual(bar.low, 40)
        XCTAssertEqual(bar.close, 85)
        XCTAssertEqual(bar.percent, 6.25)
        XCTAssertEqual(bar.contributions?["liquid"], -10)
        XCTAssertEqual(bar.contributions?["liability"], 15)
        XCTAssertEqual(bar.change, 5)
    }

    func testLegacyDaysAndCalendarBoundaries() throws {
        let calendar = Calendar(identifier: .gregorian)
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        let days = try [100.0, 120, 90, 105].enumerated().map { offset, value in
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: sunday))
            return DailySnapshot(day: day, netWorth: value, totalAssets: value, totalLiabilities: 0)
        }
        let daily = NetWorthCandle.series(days, period: .day, calendar: calendar)
        XCTAssertNil(daily[0].opening)
        XCTAssertNil(daily[1].high)
        XCTAssertNil(daily[1].low)
        XCTAssertNil(daily[1].contributions)
        XCTAssertEqual(daily[1].change, 20)
        days[2].lowestWorth = 75
        let weeks = NetWorthCandle.series(days, period: .week, calendar: calendar)
        XCTAssertEqual(weeks.map(\.close), [100, 105])
        XCTAssertEqual(weeks.last?.opening, 100)
        XCTAssertEqual(weeks.last?.high, 120)
        XCTAssertEqual(weeks.last?.low, 75)
        let months = NetWorthCandle.series(days, period: .month, calendar: calendar)
        XCTAssertEqual(months.map(\.close), [90, 105])
        XCTAssertEqual(months.last?.change, 15)
    }

    func testCustomCategoriesAndZeroBaseline() throws {
        let day = Date()
        let first = DailySnapshot(day: day, netWorth: 0, totalAssets: 0, totalLiabilities: 0,
                                  breakdown: [.liquid: 0])
        let second = DailySnapshot(day: day.addingTimeInterval(90000), netWorth: 200,
                                   totalAssets: 200, totalLiabilities: 0)
        second.breakdownJSON = DailySnapshot.encodeRaw(["custom:example": 200, "unknown": 30])
        let bar = try XCTUnwrap(NetWorthCandle.series([first, second], period: .day).last)
        XCTAssertNil(bar.percent)
        XCTAssertEqual(bar.contributions?["custom:example"], 200)
        XCTAssertNil(bar.contributions?["unknown"])
        XCTAssertTrue(NetWorthCandle.series([], period: .day).isEmpty)
    }
}
