import XCTest
@testable import Puro

final class AllocationDrawerLayoutTests: XCTestCase {
    private let layout = AllocationDrawerLayout(availableHeight: 704)

    func testDragMovesFixedPanelOnePointPerPoint() {
        for viewport: CGFloat in [320, 740, 1024] {
            let layout = AllocationDrawerLayout(availableHeight: viewport)
            let travel = viewport - 24 - AllocationDrawerLayout.handleHeight
            XCTAssertEqual(layout.height, viewport - 24)
            for expanded in [false, true] {
                var drag = AllocationDrawerLayout.Drag(origin: layout.target(expanded: expanded))
                for distance in stride(from: CGFloat.zero, through: travel, by: 4) {
                    drag.update(CGSize(width: 0, height: expanded ? distance : -distance))
                    let expected = expanded ? distance : travel - distance
                    XCTAssertEqual(layout.offset(drag.position), expected, accuracy: 0.001)
                }
            }
        }
    }

    func testOverscrollDiminishesAtBothEndsAndKeepsBackdropBounded() {
        for distance: CGFloat in [1, 20, 100, 1000] {
            let extra = -layout.offset(-distance)
            XCTAssertGreaterThan(extra, 0)
            XCTAssertLessThan(extra, min(distance, AllocationDrawerLayout.overscrollLimit))
            XCTAssertLessThan(-layout.offset(-2 * distance), 2 * extra)
            XCTAssertEqual(layout.offset(layout.travel + distance), layout.travel + extra, accuracy: 0.001)
            XCTAssertEqual(layout.progress(at: -distance), 1)
            XCTAssertEqual(layout.progress(at: layout.travel + distance), 0)
        }
        var drag = AllocationDrawerLayout.Drag(origin: -20)
        drag.update(CGSize(width: 0, height: 25))
        XCTAssertEqual(layout.offset(drag.position), 5)
    }

    func testTapAndProjectedFlickSettleInBothDirections() {
        for expanded in [false, true] {
            var drag = AllocationDrawerLayout.Drag(origin: layout.target(expanded: expanded))
            XCTAssertEqual(drag.shouldExpand(expanded: expanded, predictedY: 0, travel: layout.travel), !expanded)
            let dy: CGFloat = expanded ? 24 : -24
            drag.update(CGSize(width: 0, height: dy))
            XCTAssertEqual(drag.shouldExpand(expanded: expanded, predictedY: dy, travel: layout.travel), expanded)
            XCTAssertEqual(drag.shouldExpand(expanded: expanded, predictedY: dy * 20, travel: layout.travel), !expanded)
            drag.update(.zero)
            XCTAssertFalse(drag.isTap)
        }
    }

    func testSpringInheritsReleaseVelocityAndCanBeInterrupted() {
        let snap = AllocationDrawerLayout.Snap(from: 500, to: 0, velocity: -800, start: 1)
        XCTAssertEqual(snap.position(at: 1), 500, accuracy: 0.001)
        let dt = 0.00001
        let velocity = (snap.position(at: 1 + dt) - 500) / CGFloat(dt)
        XCTAssertEqual(velocity, -800, accuracy: 5)

        let current = snap.position(at: 1.06)
        XCTAssertGreaterThan(current, 0)
        XCTAssertLessThan(current, 500)
        var drag = AllocationDrawerLayout.Drag(origin: current)
        drag.update(CGSize(width: 0, height: 12))
        XCTAssertEqual(layout.offset(drag.position), current + 12, accuracy: 0.001)
        XCTAssertFalse(drag.shouldExpand(expanded: true, predictedY: 301 - current, travel: layout.travel))
        XCTAssertTrue(drag.shouldExpand(expanded: true, predictedY: 299 - current, travel: layout.travel))
        XCTAssertEqual(snap.position(at: 5), 0)
    }

    func testShortViewportNeverDividesByZeroOrOffsetsHandle() {
        let layout = AllocationDrawerLayout(availableHeight: 0)
        XCTAssertEqual(layout.height, AllocationDrawerLayout.handleHeight)
        XCTAssertEqual(layout.offset(-30), 0)
        XCTAssertEqual(layout.offset(30), 0)
        XCTAssertEqual(layout.progress(at: 0), 0)
    }
}
