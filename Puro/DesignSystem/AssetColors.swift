import SwiftUI

/// 首页与抽屉共用色条，分配图中的背景和文字始终成对使用。
struct AssetColors: Equatable, Sendable {
    let stripe: Color
    let tile: Color
    let onTile: Color

    fileprivate static let investment = AssetColors(
        stripe: Color(light: 0x27292C, dark: 0xE0E1E2),
        tile: Color(light: 0x343638, dark: 0x424447),
        onTile: .white
    )
    fileprivate static let liquid = AssetColors(
        stripe: Color(light: 0x6E7379, dark: 0xA4A7AA),
        tile: Color(light: 0x969B9F, dark: 0x979A9C),
        onTile: Color(hex: 0x14191E)
    )
    fileprivate static let fixed = AssetColors(
        stripe: Color(light: 0x929598, dark: 0x83878B),
        tile: Color(light: 0xC1C4C6, dark: 0xB7BABC),
        onTile: Color(hex: 0x14191E)
    )
    fileprivate static let receivable = AssetColors(
        stripe: Color(light: 0x808184, dark: 0xC4C5C6),
        tile: Color(light: 0xE1E2E2, dark: 0xD6D7D7),
        onTile: Color(hex: 0x14191E)
    )
    fileprivate static let liability = AssetColors(
        stripe: Color(light: 0x515254, dark: 0x959594),
        tile: Color(light: 0x606266, dark: 0x595B5D),
        onTile: .white
    )

    static func portfolio(at index: Int) -> AssetColors {
        let categories = AssetCategory.allCases
        return categories[index % categories.count].colors
    }
}

extension AssetCategory {
    var colors: AssetColors {
        switch self {
        case .investment: .investment
        case .liquid: .liquid
        case .fixed: .fixed
        case .receivable: .receivable
        case .liability: .liability
        }
    }
}
