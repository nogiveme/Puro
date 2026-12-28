import CoreImage
import XCTest
@testable import Puro

final class CardImagingTests: XCTestCase {
    func testEstimatedEdgeCoordinatesUseTopLeftOrigin() throws {
        let background = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 180, height: 240))
        let card = CIImage(color: .white).cropped(to: CGRect(x: 18, y: 90, width: 144, height: 90))
        let estimate = try XCTUnwrap(CardImaging.estimatedOutline(card.composited(over: background)))
        XCTAssertEqual(estimate.center.x, 90, accuracy: 3)
        XCTAssertEqual(estimate.center.y, 105, accuracy: 3)
    }

    func testGuideCropsWithoutAVisionRectangle() throws {
        let size = CGSize(width: 540, height: 720)
        let checker = try XCTUnwrap(CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputColor0": CIColor(red: 0.24, green: 0.24, blue: 0.24),
            "inputColor1": CIColor(red: 0.78, green: 0.78, blue: 0.78),
            "inputWidth": 13
        ])?.outputImage)
        let image = checker.cropped(to: CGRect(origin: .zero, size: size))
        for portrait in [false, true] {
            let crop = try CardImaging.crop(image, viewport: size, portrait: portrait)
            let expected = CardOutline.guide(in: size, portrait: portrait).integral
            XCTAssertEqual(crop.width, Int(expected.width))
            XCTAssertEqual(crop.height, Int(expected.height))
        }
    }

    func testUncertainMatchOnlyOffersRetakeAndSearch() {
        XCTAssertFalse(CardScanIssue.unknown.offersOtherActions)
        XCTAssertFalse(CardScanIssue.photo(.blur).offersOtherActions)
        XCTAssertTrue(CardScanIssue.permission.offersOtherActions)
    }
}
