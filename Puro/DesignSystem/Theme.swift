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
    static let appBackground = Color(light: 0xF4F4F4, dark: 0x121314)
    static let appCard = Color(light: 0xFFFFFF, dark: 0x212224)
    static let appElevated = Color(light: 0xE8E9EA, dark: 0x2E3033)
    static let appStroke = Color(light: 0xD9DBDC, dark: 0x393A3D)
    static let appPrimaryText = Color(light: 0x1B1C1E, dark: 0xF4F4F4)
    static let appSecondaryText = Color(light: 0x54575A, dark: 0xBDBFC2)
    static let appTertiaryText = Color(light: 0x6A6D70, dark: 0xA0A1A3)
    static let appPositive = Color(light: 0x26634F, dark: 0x8AD1AE)
    static let appNegative = Color(light: 0x9D3C41, dark: 0xE49A9D)
}

// MARK: - Change colors

/// 涨跌配色：默认红涨绿跌，可在设置里切换。
enum ChangePalette {
    static let defaultRedUpGreenDown = true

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
    func appTheme(_ theme: AccentTheme) -> some View {
        environment(\.appAccent, theme.color)
            .environment(\.appOnAccent, theme.onAccent)
            .tint(theme.color)
    }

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

// MARK: - Environment

private struct AppAccentKey: EnvironmentKey {
    static let defaultValue: Color = AccentTheme.graphite.color
}

extension EnvironmentValues {
    @Entry var appOnAccent: Color = AccentTheme.graphite.onAccent
    @Entry var displayCurrency: DisplayCurrency = DisplayCurrency(.cny)

    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}

// MARK: - Typography

/// 自定义字号保留原设计的基准大小，随系统或应用内选择的动态字体缩放。
private struct ScaledAppFont: ViewModifier {
    @ScaledMetric var size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}

extension View {
    func appFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(ScaledAppFont(size: size, weight: weight))
    }

    func appNumber(_ size: CGFloat, weight: Font.Weight = .bold) -> some View {
        appFont(size, weight: weight).monospacedDigit()
    }
}
