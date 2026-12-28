import SwiftUI

/// 标准档位为 34 / 28 / 22 / 17 / 15 / 13 / 12 pt。
/// 使用系统文字样式，让各层级按自己的 Dynamic Type 曲线缩放。
enum AppTextStyle: CaseIterable {
    case hero, largeTitle, title
    case body, listTitle, primaryButton
    case subheadline, sectionTitle
    case footnote, caption, badge

    var font: Font {
        switch self {
        case .hero: .largeTitle.bold()
        case .largeTitle: .title.bold()
        case .title: .title2.weight(.semibold)
        case .body: .body
        case .listTitle, .primaryButton: .body.weight(.semibold)
        case .subheadline: .subheadline
        case .sectionTitle: .subheadline.weight(.semibold)
        case .footnote: .footnote
        case .caption: .caption
        case .badge: .caption.weight(.semibold)
        }
    }
}

enum AmountStyle: CaseIterable {
    case hero, row, subtotal, secondary, change

    var textStyle: AppTextStyle {
        switch self {
        case .hero: .hero
        case .row: .listTitle
        case .subtotal: .sectionTitle
        case .secondary: .footnote
        case .change: .badge
        }
    }
}

extension View {
    func appFont(_ style: AppTextStyle) -> some View {
        font(style.font)
    }

    func appNumber(_ style: AmountStyle) -> some View {
        font(style.textStyle.font.monospacedDigit())
    }
}

/// 固定容器内的 SF Symbols 独立于文字字号，只有 Image 可使用。
enum AppSymbolStyle {
    case disclosure, small, toolbar, action, feature, placeholder
    case institution(CGFloat), cash(CGFloat)

    var font: Font {
        switch self {
        case .disclosure: .system(size: 12, weight: .semibold)
        case .small: .system(size: 14)
        case .toolbar: .system(size: 17, weight: .semibold)
        case .action: .system(size: 21)
        case .feature: .system(size: 25)
        case .placeholder: .system(size: 34)
        case .institution(let side): .system(size: side * 0.42, weight: .semibold)
        case .cash(let scale): .system(size: 26 * scale)
        }
    }
}

extension Image {
    func appSymbol(_ style: AppSymbolStyle) -> some View {
        font(style.font)
    }
}
