import XCTest
@testable import Puro

final class CategoryPagingTests: XCTestCase {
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

    func testInvestmentSwipesRespectVerticalScrollingAndEdges() {
        let filters = InvestmentFilter.allCases
        func swipe(_ index: Int, _ dx: CGFloat, _ dy: CGFloat = 0) -> InvestmentFilter {
            let distance = CGSize(width: dx, height: dy)
            return filters[CategoryPaging.destination(from: index, count: filters.count,
                                                      translation: distance, predicted: distance)]
        }
        XCTAssertEqual(swipe(0, 120), .all)
        XCTAssertEqual(swipe(0, -120), .stock)
        XCTAssertEqual(swipe(1, -120), .fund)
        XCTAssertEqual(swipe(2, -120), .fund)
        XCTAssertEqual(swipe(2, 120), .stock)
        XCTAssertEqual(swipe(1, 100, 200), .stock)
    }
}
