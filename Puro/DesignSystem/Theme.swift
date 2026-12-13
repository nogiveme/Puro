import SwiftUI
import UIKit
import Foundation

// MARK: - Metrics

enum Theme {
    enum Radius {
        static let card: CGFloat = 20
        static let tile: CGFloat = 12
        static let sheet: CGFloat = 28
    }

    enum Spacing {
        static let screen: CGFloat = 20
        static let card: CGFloat = 16
        static let section: CGFloat = 24
    }
}

// MARK: - Dynamic colors

extension UIColor {
    convenience init(hexValue: UInt32) {
        self.init(
            red: CGFloat((hexValue >> 16) & 0xFF) / 255,
            green: CGFloat((hexValue >> 8) & 0xFF) / 255,
            blue: CGFloat(hexValue & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hexValue: hex))
    }

    init(hexString: String) {
        let trimmed = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(trimmed, radix: 16) ?? 0x8E8E93
        self.init(hex: value)
    }

    /// 明暗双模式语义色。
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hexValue: dark) : UIColor(hexValue: light)
        })
    }
}

extension Color {
    static let appBackground = Color(light: 0xF6F6F9, dark: 0x0A0A0F)
    static let appCard = Color(light: 0xFFFFFF, dark: 0x17171D)
    static let appElevated = Color(light: 0xF1F1F5, dark: 0x23232C)
    static let appStroke = Color(light: 0xECECF1, dark: 0x2B2B35)
    static let appPrimaryText = Color(light: 0x14141A, dark: 0xF5F5F7)
    static let appSecondaryText = Color(light: 0x8A8A94, dark: 0x8E8E99)
    static let appTertiaryText = Color(light: 0xB4B4BE, dark: 0x6E6E78)
    static let appPositive = Color(light: 0x0EA47A, dark: 0x30D68A)
    static let appNegative = Color(light: 0xE5484D, dark: 0xFF6B6B)
    static let appSelection = Color(light: 0xE7E3FF, dark: 0x2C2645)
}

// MARK: - Change colors

/// 涨跌配色：默认绿涨红跌，可在设置里切换为 A 股习惯的红涨绿跌。
enum ChangePalette {
    static func tint(for value: Double, redUpGreenDown: Bool) -> Color {
        let isUp = value >= 0
        if redUpGreenDown {
            return isUp ? Color.appNegative : Color.appPositive
        }
        return isUp ? Color.appPositive : Color.appNegative
    }
}

// MARK: - Card chrome

extension View {
    func appCardStyle(radius: CGFloat = Theme.Radius.card) -> some View {
        background(Color.appCard, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: Color.black.opacity(0.05), radius: 16, x: 0, y: 8)
    }

    func appScreenBackground() -> some View {
        background {
            Color.appBackground.ignoresSafeArea()
        }
    }
}

// MARK: - Accent

private struct AppAccentKey: EnvironmentKey {
    static let defaultValue: Color = AccentTheme.purple.color
}

extension EnvironmentValues {
    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}

// MARK: - Typography helpers

extension Font {
    static func appNumber(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}
