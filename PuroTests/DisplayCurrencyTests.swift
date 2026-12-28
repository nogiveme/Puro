import XCTest
import UIKit
@testable import Puro

final class DisplayCurrencyTests: XCTestCase {
    @MainActor
    func testCurrencyFlagAssets() {
        let regions = ["CN", "US", "HK", "EU", "JP", "GB", "SG", "AU", "CA", "KR", "CH", "TW"]
        XCTAssertEqual(AppCurrency.allCases.map(\.flagAssetName), regions.map { "CurrencyFlag" + $0 })
        for currency in AppCurrency.allCases {
            XCTAssertNotNil(UIImage(named: currency.flagAssetName), currency.rawValue)
        }
    }

    func testAmountsKeepCurrencySymbols() {
        XCTAssertEqual(AppCurrency.allCases.map(\.symbol), [
            "¥", "$", "HK$", "€", "JP¥", "£", "S$", "A$", "C$", "₩", "CHF\u{00a0}", "NT$"
        ])
        XCTAssertEqual(DisplayCurrency(.chf, rate: 1).formatted(50), "CHF\u{00a0}50")
    }

    func testMissingAndInvalidRatesUseRenminbiForBothValueAndSymbol() {
        for rate: Double? in [nil, 0, -1, .nan, .infinity] {
            let money = DisplayCurrency(.usd, rate: rate)
            XCTAssertEqual(money.currency, .cny)
            XCTAssertEqual(money.formatted(1_234.56), "¥1,234.56")
        }
        XCTAssertEqual(DisplayCurrency(.cny, rate: 12).formatted(500), "¥500")
    }

    func testAmountsAreConvertedBeforeGroupingAndRounding() {
        let money = DisplayCurrency(.usd, rate: 0.125)
        XCTAssertEqual(money.amount(8_002), 1_000.25)
        XCTAssertEqual(money.formatted(8_002), "$1,000.25")
        XCTAssertEqual(money.formatted(-8_002), "-$1,000.25")
        XCTAssertEqual(money.formatted(8, decimals: true), "$1.00")
        XCTAssertEqual(money.change(8_002, percent: 0.37), "+$1,000.25 (+0.37%)")
        XCTAssertEqual(DisplayCurrency(.usd, rate: 0.14919).formatted(100), "$14.92")
        XCTAssertEqual(MoneyFormat.grouped(4_321.789), "4,322")
        XCTAssertEqual(MoneyFormat.grouped(4_321.789, decimals: true), "4,321.79")
    }

    func testWholeUnitCurrenciesPreservePrecisionForUnitPrices() {
        let yen = DisplayCurrency(.jpy, rate: 20.75)
        XCTAssertEqual(yen.formatted(1), "JP¥21")
        XCTAssertEqual(yen.unitPrice(1, isFund: false), "JP¥20.75")
        XCTAssertEqual(yen.unitPrice(0.01, isFund: true), "JP¥0.2075")
        XCTAssertEqual(DisplayCurrency(.krw, rate: 200.25).formatted(1), "₩200")
        XCTAssertEqual(DisplayCurrency(.hkd, rate: 1.25).formatted(1, signed: true), "+HK$1.25")
    }

    func testChangingTheDisplayCurrencyLeavesInputInRenminbi() {
        XCTAssertEqual(DisplayCurrency(.cny).inputPrefix, "¥")
        for currency in AppCurrency.allCases where currency != .cny {
            XCTAssertEqual(DisplayCurrency(currency, rate: 2).inputPrefix, "CNY")
        }
    }
}
