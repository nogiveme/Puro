import SwiftUI
import UIKit
import XCTest
@testable import Puro

@MainActor
final class TypographyTests: XCTestCase {
    func testSettingsResolveToDynamicType() {
        XCTAssertEqual(AppFontSize.allCases, [.system, .small, .standard, .large, .extraLarge])
        XCTAssertEqual(AppFontSize.small.resolved(system: .large), .small)
        XCTAssertEqual(AppFontSize.standard.resolved(system: .small), .large)
        XCTAssertEqual(AppFontSize.large.resolved(system: .small), .xLarge)
        XCTAssertEqual(AppFontSize.extraLarge.resolved(system: .small), .xxxLarge)
        for size in DynamicTypeSize.allCases {
            XCTAssertEqual(AppFontSize.system.resolved(system: size), size)
        }
    }

    func testTextAndAmountRolesGrowWithSettings() {
        func width(_ content: some View, _ setting: AppFontSize) -> CGFloat {
            let root = content.dynamicTypeSize(setting.resolved(system: .large)).fixedSize()
            let host = UIHostingController(rootView: root)
            return host.sizeThatFits(in: CGSize(width: 2000, height: 1000)).width
        }

        for style in AppTextStyle.allCases {
            let text = Text("资产分配与持仓市值").appFont(style)
            XCTAssertLessThan(width(text, .small), width(text, .extraLarge), "\(style)")
        }
        for style in AmountStyle.allCases {
            let amount = Text("123,456.78").appNumber(style)
            XCTAssertLessThan(width(amount, .small), width(amount, .extraLarge), "\(style)")
        }
    }

    func testLargeHandlePreservesDrawerEndpoints() {
        let layout = AllocationDrawerLayout(availableHeight: 704, handleHeight: 110)
        XCTAssertEqual(layout.target(expanded: false), layout.height - 110)
        XCTAssertEqual(layout.target(expanded: true), 0)
    }
}
