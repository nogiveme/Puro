import XCTest
import SwiftUI
@testable import Puro

final class CategoryPagingTests: XCTestCase {
    func testSegmentCornersPreserveIndicatorBoundsDuringDrag() {
        XCTAssertEqual(Theme.Radius.segment, 6)
        for widths: [CGFloat] in [[73, 88, 73], [58, 58, 58]] {
            for progress in stride(from: CGFloat.zero, through: 2, by: 0.25) {
                var frame = CategoryPaging.indicator(widths: widths, progress: progress)
                frame.size.height = 38
                let path = Theme.segmentShape.path(in: frame)
                XCTAssertEqual(path.boundingRect, frame)
                // 用实际曲线路径取样，避开边界上的点。
                let outline = path.cgPath
                XCTAssertFalse(outline.contains(CGPoint(x: frame.minX + 0.5, y: frame.minY + 0.5)))
                XCTAssertTrue(outline.contains(CGPoint(x: frame.minX + 4, y: frame.minY + 4)))
            }
        }
    }

    func testWalletSliderFollowsTextWidthsAndGaps() {
        XCTAssertEqual(WalletSection.allCases.map(\.rawValue), ["借记卡", "电子钱包", "信用卡"])
        let widths: [CGFloat] = [73, 88, 73]
        let middle = CategoryPaging.indicator(widths: widths, progress: 1)
        XCTAssertEqual(middle.minX, 79)
        XCTAssertEqual(middle.width, 88)
        let half = CategoryPaging.indicator(widths: widths, progress: 0.5)
        XCTAssertEqual(half.minX, 39.5)
        XCTAssertEqual(half.width, 80.5)
        XCTAssertEqual(CategoryPaging.indicator(widths: widths, progress: 2).minX, 173)
    }

    func testDraggingIndicatorMatchesContentProgressForBothScreensAndLargeType() {
        for widths: [CGFloat] in [[73, 88, 73], [58, 58, 58], [110, 140, 125]] {
            for index in widths.indices {
                let origin = CategoryPaging.indicator(widths: widths, progress: CGFloat(index)).midX
                for progress in stride(from: CGFloat.zero, through: 2, by: 0.125) {
                    let dx = CategoryPaging.indicator(widths: widths, progress: progress).midX - origin
                    XCTAssertEqual(CategoryPaging.sliderProgress(widths: widths, from: index, dx: dx),
                                   progress, accuracy: 0.001)
                }
            }
            XCTAssertEqual(CategoryPaging.sliderProgress(widths: widths, from: 1, dx: -500), 0)
            XCTAssertEqual(CategoryPaging.sliderProgress(widths: widths, from: 1, dx: 500), 2)
        }
    }

    func testNativeScrollProgressClampsBounceAndHandlesResizing() {
        XCTAssertEqual(InvestmentFilter.allCases, [.all, .stock, .fund])
        XCTAssertEqual(CategoryPaging.progress(offset: -30, width: 320, count: 3), 0)
        XCTAssertEqual(CategoryPaging.progress(offset: 480, width: 320, count: 3), 1.5)
        XCTAssertEqual(CategoryPaging.progress(offset: 480, width: 480, count: 3), 1)
        XCTAssertEqual(CategoryPaging.progress(offset: 710, width: 320, count: 3), 2)
        XCTAssertEqual(CategoryPaging.progress(offset: 12, width: 0, count: 3), 0)
    }
}
