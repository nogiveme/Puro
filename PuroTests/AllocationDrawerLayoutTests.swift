import XCTest
@testable import Puro

final class AllocationDrawerLayoutTests: XCTestCase {
    func testDragMovesFixedPanelOnePointPerPointAndClampsBothEnds() {
        for viewport: CGFloat in [320, 740, 1024] {
            let layout = AllocationDrawerLayout(availableHeight: viewport)
            let travel = viewport - 24 - AllocationDrawerLayout.handleHeight
            XCTAssertEqual(layout.height, viewport - 24)
            for distance in stride(from: CGFloat(-40), through: travel + 40, by: 4) {
                let opening = layout.progress(expanded: false, translation: -distance)
                let closing = layout.progress(expanded: true, translation: distance)
                let clamped = min(max(distance, 0), travel)
                XCTAssertEqual(layout.offset(progress: opening), travel - clamped, accuracy: 0.001)
                XCTAssertEqual(layout.offset(progress: closing), clamped, accuracy: 0.001)
            }
        }
    }

    func testTapAndProjectedFlickSettleInBothDirections() {
        let layout = AllocationDrawerLayout(availableHeight: 704)
        for expanded in [false, true] {
            XCTAssertEqual(layout.shouldExpand(expanded: expanded, translation: .zero, predictedY: 0), !expanded)
            let drag = CGSize(width: 0, height: expanded ? 24 : -24)
            XCTAssertEqual(layout.shouldExpand(expanded: expanded, translation: drag, predictedY: drag.height), expanded)
            XCTAssertEqual(layout.shouldExpand(expanded: expanded, translation: drag, predictedY: drag.height * 20), !expanded)
        }
    }

    func testShortViewportNeverDividesByZeroOrOffsetsHandle() {
        let layout = AllocationDrawerLayout(availableHeight: 0)
        XCTAssertEqual(layout.height, AllocationDrawerLayout.handleHeight)
        XCTAssertEqual(layout.offset(progress: layout.progress(expanded: false, translation: 0)), 0)
    }
}
