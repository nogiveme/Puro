import Foundation
import SwiftUI
import XCTest
@testable import Puro

@MainActor
final class GraphiteColorTests: XCTestCase {
    func testSemanticColorsAndDefaultAccent() {
        assertColors(.appBackground, 0xF4F4F4, 0x121314)
        assertColors(.appCard, 0xFFFFFF, 0x212224)
        assertColors(.appElevated, 0xE8E9EA, 0x2E3033)
        assertColors(.appStroke, 0xD9DBDC, 0x393A3D)
        assertColors(.appPrimaryText, 0x1B1C1E, 0xF4F4F4)
        assertColors(.appSecondaryText, 0x54575A, 0xBDBFC2)
        assertColors(.appTertiaryText, 0x6A6D70, 0xA0A1A3)
        assertColors(.appPositive, 0x26634F, 0x8AD1AE)
        assertColors(.appNegative, 0x9D3C41, 0xE49A9D)

        let defaults = EnvironmentValues()
        assertColors(defaults.appAccent, 0x252628, 0xE5E5E6)
        assertColors(defaults.appOnAccent, 0xFFFFFF, 0x1B1C1E)
        assertColors(AccentTheme.graphite.color, 0x252628, 0xE5E5E6)
        assertColors(AccentTheme.graphite.swatch, 0x252628, 0xE5E5E6)
        assertColors(AccentTheme.graphite.onAccent, 0xFFFFFF, 0x1B1C1E)
    }

    func testStoredThemesAndFallback() {
        XCTAssertEqual(SettingsKey.accentTheme, "puro.accentTheme")
        XCTAssertEqual(AccentTheme.allCases.first, .graphite)
        XCTAssertEqual(AccentTheme.graphite.title, "石墨灰")
        XCTAssertEqual(AccentTheme.graphite.rawValue, "graphite")
        XCTAssertEqual(AccentTheme.stored("graphite"), .graphite)
        XCTAssertEqual(AccentTheme.stored(nil), .graphite)
        XCTAssertEqual(AccentTheme.stored("unknown"), .graphite)
        let legacy: [(String, AccentTheme, Int, Int)] = [
            ("purple", .iris, 0x556DEA, 0x556DEA),
            ("orange", .coral, 0xFD8D6A, 0xAF4930),
            ("green", .sand, 0xE6DAAE, 0x806629),
            ("blue", .ivory, 0xF4F5EB, 0x63694B),
            ("pink", .taupe, 0xA99E8E, 0x726557)
        ]
        for (key, theme, swatch, accent) in legacy {
            XCTAssertEqual(AccentTheme.stored(key), theme)
            XCTAssertEqual(theme.rawValue, key)
            assertColors(theme.swatch, swatch, swatch)
            assertColors(theme.color, accent, accent)
            assertColors(theme.onAccent, 0xFFFFFF, 0xFFFFFF)
        }
    }

    func testCategoryColorsAndPortfolioRotation() {
        let expected: [(AssetCategory, Int, Int, Int, Int, Int)] = [
            (.investment, 0x27292C, 0xE0E1E2, 0x343638, 0x424447, 0xFFFFFF),
            (.liquid,     0x6E7379, 0xA4A7AA, 0x969B9F, 0x979A9C, 0x14191E),
            (.fixed,      0x929598, 0x83878B, 0xC1C4C6, 0xB7BABC, 0x14191E),
            (.receivable, 0x808184, 0xC4C5C6, 0xE1E2E2, 0xD6D7D7, 0x14191E),
            (.liability,  0x515254, 0x959594, 0x606266, 0x595B5D, 0xFFFFFF)
        ]
        XCTAssertEqual(AssetCategory.allCases, expected.map { $0.0 })
        for (index, row) in expected.enumerated() {
            let (category, stripe, darkStripe, tile, darkTile, label) = row
            assertColors(category.colors.stripe, stripe, darkStripe)
            assertColors(category.colors.tile, tile, darkTile)
            assertColors(category.colors.onTile, label, label)
            XCTAssertEqual(AssetColors.portfolio(at: index), category.colors)
        }
        XCTAssertEqual(AssetColors.portfolio(at: 5), AssetCategory.investment.colors)
    }

    func testPersistedColorsKeepOriginalPalette() {
        let original = ["#556DEA", "#FD8D6A", "#E6DAAE", "#F4F5EB", "#A99E8E"]
        XCTAssertEqual(AssetCategory.allCases.map(\.defaultBrandHex), original)
        XCTAssertEqual((0...5).map { AssetCategory.groupColorHex(at: $0) }, original + [original[0]])
        let rows = AssetCategory.allCases.map { CSVAccountRow(name: $0.title, category: $0) }
        XCTAssertEqual(CSVService.makeAccounts(from: rows, startingOrder: 0).map(\.brandHex), original)
        XCTAssertEqual(AssetGroup(name: "新分组").colorHex, original[0])
        XCTAssertEqual(InstitutionCatalog.preset(named: "招商银行")?.brandHex, "#E60012")
    }

    func testChangePaletteTreatsZeroAsUpAndReversesBothDirections() {
        for value in [-1.0, 0.0, 1.0] {
            for redUp in [false, true] {
                let tint = ChangePalette.tint(for: value, redUpGreenDown: redUp)
                XCTAssertEqual(tint, (value >= 0) == redUp ? Color.appNegative : Color.appPositive)
            }
        }
    }

    func testGraphiteContrastIncludingTintedBackgrounds() {
        for scheme in [ColorScheme.light, .dark] {
            let graphite = AccentTheme.graphite
            assertContrast(graphite.onAccent, on: graphite.color, scheme: scheme)
            assertContrast(graphite.color, on: .appBackground, scheme: scheme, tint: 0.16)
            assertContrast(.appSecondaryText, on: .appElevated, scheme: scheme)
            for surface in [Color.appBackground, .appCard] {
                for text in [Color.appPrimaryText, .appSecondaryText, .appTertiaryText] {
                    assertContrast(text, on: surface, scheme: scheme)
                }
                for change in [Color.appPositive, .appNegative] {
                    assertContrast(change, on: surface, scheme: scheme, tint: 0.14)
                }
            }
            for category in AssetCategory.allCases {
                let colors = category.colors
                assertContrast(colors.stripe, on: .appCard, scheme: scheme, minimum: 3)
                assertContrast(colors.onTile, on: colors.tile, scheme: scheme)
            }
        }
    }

    private func components(_ color: Color, _ scheme: ColorScheme) -> [Double] {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let resolved = color.resolve(in: environment)
        XCTAssertEqual(resolved.opacity, 1, accuracy: 0.0001)
        return [Double(resolved.red), Double(resolved.green), Double(resolved.blue)]
    }

    private func assertColors(_ color: Color, _ light: Int, _ dark: Int, line: UInt = #line) {
        for (scheme, expected) in [(ColorScheme.light, light), (.dark, dark)] {
            let rgb = components(color, scheme).reduce(0) { ($0 << 8) + Int(($1 * 255).rounded()) }
            XCTAssertEqual(rgb, expected, "\(scheme)", line: line)
        }
    }

    private func assertContrast(
        _ color: Color, on surface: Color, scheme: ColorScheme,
        tint: Double = 0, minimum: Double = 4.5, line: UInt = #line
    ) {
        // 先按 sRGB 合成半透明底色，再线性化计算 WCAG 相对亮度。
        func luminance(_ channels: [Double]) -> Double {
            let linear = channels.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let foreground = components(color, scheme)
        let background = components(surface, scheme)
        let a = luminance(foreground)
        let b = luminance(zip(foreground, background).map { $0 * tint + $1 * (1 - tint) })
        let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
        XCTAssertGreaterThanOrEqual(ratio, minimum, "\(scheme) \(color) / \(surface)", line: line)
    }
}
