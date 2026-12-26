import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import Puro

final class InstitutionCatalogTests: XCTestCase {
    func testNamedInstitutionsHaveDistinctBrandAssets() {
        let assets = InstitutionCatalog.presets.compactMap(\.logoAsset)
        XCTAssertEqual(assets.count, 10)
        XCTAssertEqual(Set(assets).count, assets.count)
        XCTAssertEqual(InstitutionCatalog.logoAsset(for: "微信"), "InstitutionWeChatPay")
        XCTAssertEqual(InstitutionCatalog.logoAsset(for: "微信支付"), InstitutionCatalog.logoAsset(for: "微信零钱"))
        XCTAssertEqual(InstitutionCatalog.logoAsset(for: "招商银行"), "InstitutionCMB")
        XCTAssertEqual(InstitutionCatalog.logoAsset(for: "支付宝"), "InstitutionAlipay")
        XCTAssertEqual(InstitutionCatalog.logoAsset(for: "云闪付"), "InstitutionUnionPay")
    }

    func testCustomAndGenericTypesKeepTheirFallbacks() {
        for name in ["现金", "证券账户", "其他", "自定义银行", "微信备用金", ""] {
            XCTAssertNil(InstitutionCatalog.logoAsset(for: name))
        }
    }

    #if canImport(UIKit)
    @MainActor
    func testInstitutionImagesLoadFromTheAppBundle() throws {
        for asset in InstitutionCatalog.presets.compactMap(\.logoAsset) {
            let image = try XCTUnwrap(UIImage(named: asset), asset)
            XCTAssertEqual(image.size.width, image.size.height, asset)
        }
    }
    #endif
}
