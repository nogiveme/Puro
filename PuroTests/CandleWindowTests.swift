import XCTest
import CoreGraphics
@testable import Puro

final class CandleWindowTests: XCTestCase {
    func testHorizontalSwipeDestinationsAndVerticalRejection() {
        XCTAssertEqual(AllocationPage.destination(for: CGPoint(x: 75, y: 12)), .history)
        XCTAssertEqual(AllocationPage.destination(for: CGPoint(x: -75, y: 12)), .assets)
        XCTAssertNil(AllocationPage.destination(for: CGPoint(x: -20, y: 0)))
        XCTAssertNil(AllocationPage.destination(for: CGPoint(x: -90, y: 95)))
    }

    func testTicksAndInspectionUseSameColumnCenters() {
        for width in [CGFloat(280), 320, 368, 700] {
            for count in [1, 2, 7, 24, 30, 45, 120] {
                let axis = CandleAxis(width: width, count: count)
                XCTAssertEqual(axis.ticks.first, 0)
                XCTAssertEqual(axis.ticks.last, count - 1)
                XCTAssertEqual(axis.index(at: -1), 0)
                XCTAssertEqual(axis.index(at: width), count - 1)
                for index in 0..<count {
                    XCTAssertEqual(axis.index(at: axis.center(index)), index)
                }
                for (a, b) in zip(axis.ticks, axis.ticks.dropFirst()) {
                    XCTAssertGreaterThanOrEqual(axis.center(b) - axis.center(a), 48 - 0.001)
                }
            }
        }
    }

    func testZoomAndPanReachBothEndsOfLongHistory() {
        let initial = CandleWindow(count: 30)
        XCTAssertEqual(initial.range(total: 365), 335..<365)
        let wide = initial.adjusted(total: 365, scale: 0.5)
        XCTAssertEqual(wide.range(total: 365), 305..<365)
        let shifted = wide.adjusted(total: 365, scale: 1, drag: 0.5)
        XCTAssertEqual(shifted.range(total: 365), 275..<335)
        XCTAssertEqual(shifted.adjusted(total: 365, scale: 2, anchor: 0.5).range(total: 365), 290..<320)
        XCTAssertEqual(shifted.adjusted(total: 365, scale: 1, drag: 10).range(total: 365), 0..<60)
        XCTAssertEqual(shifted.adjusted(total: 365, scale: 1, drag: -10), wide)
    }

    func testBoundsAndShortHistories() {
        let window = CandleWindow(count: 30, offset: 55)
        XCTAssertEqual(window.range(total: 0), 0..<0)
        XCTAssertEqual(window.range(total: 1), 0..<1)
        XCTAssertEqual(window.adjusted(total: 3, scale: 5).range(total: 3), 0..<3)
        XCTAssertEqual(window.adjusted(total: 200, scale: 0.01).count, 120)
        XCTAssertEqual(window.adjusted(total: 200, scale: 20).count, 8)
    }
}
