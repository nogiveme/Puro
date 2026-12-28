import SwiftUI

// MARK: - Amount

/// 统一金额展示，支持隐藏模式（眼睛图标）与正负号。
struct AmountText: View {
    @Environment(\.displayCurrency) private var money
    let value: Double
    let style: AmountStyle
    var hidden: Bool = false
    var signed: Bool = false

    var body: some View {
        let text = hidden ? "\(money.currency.symbol)••••••" : money.formatted(value, signed: signed)
        AmountLabel(text: text, style: style)
            .foregroundStyle(Color.appPrimaryText)
            .privacySensitive()
    }
}

/// 先按原字号展示，长金额逐级回退，最终允许换行，避免省略金额尾数。
struct AmountLabel: View {
    let text: String
    let style: AmountStyle

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).appNumber(style).fixedSize()
            if style == .hero {
                Text(text).appFont(.title).monospacedDigit().fixedSize()
            }
            Text(text).appNumber(style == .hero ? .row : style)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Change chip

struct ChangeChip: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .appNumber(.change)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

// MARK: - Section card

struct SectionCard<Content: View>: View {
    var padding: CGFloat
    private let content: Content

    init(padding: CGFloat = Theme.Spacing.card, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCardStyle()
    }
}

/// 字号放大或金额较长时，将数值放到标题下方，避免截断。
struct ValueRow<Label: View, Value: View>: View {
    let label: Label
    let value: Value

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                label.fixedSize()
                Spacer(minLength: 0)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
                label
                value
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
    }
}

// MARK: - Home category card

struct CategoryCard: View {
    let category: AssetCategory
    let amount: Double
    let hidden: Bool
    var customTitle: String?
    var paletteIndex: Int = 1

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(customTitle == nil ? category.colors.stripe : AssetColors.portfolio(at: paletteIndex).stripe)
                .frame(width: 4, height: 22)
            ValueRow(
                label: Text(customTitle ?? category.title)
                    .appFont(.listTitle)
                    .foregroundStyle(Color.appPrimaryText),
                value: balance
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .appCardStyle(radius: 16)
    }

    private var balance: some View {
        HStack(spacing: 4) {
            if category.isLiability {
                Image(systemName: "minus.circle")
                    .appSymbol(.disclosure)
                    .foregroundStyle(Color.appSecondaryText)
            }
            AmountText(value: amount, style: .row, hidden: hidden)
        }
    }
}

// MARK: - Settings rows

struct SettingsRow<Trailing: View>: View {
    let symbol: String
    let title: String
    private let trailing: Trailing

    init(symbol: String, title: String, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.appBackground)
                .frame(width: 32, height: 32)
                .overlay(
                    Image(systemName: symbol)
                        .appSymbol(.toolbar)
                        .foregroundStyle(Color.appPrimaryText)
                )

            ValueRow(label: Text(title), value: trailing)
                .appFont(.body)
                .foregroundStyle(Color.appPrimaryText)
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

struct SettingsDisclosure: View {
    var value: String?

    var body: some View {
        HStack(spacing: 4) {
            if let value {
                Text(value).appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
            }
            Image(systemName: "chevron.right")
                .appSymbol(.disclosure)
                .foregroundStyle(Color.appTertiaryText)
        }
    }
}

struct SettingsCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .padding(.horizontal, 14)
        .appCardStyle(radius: 18)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Divider()
            .overlay(Color.appStroke)
            .padding(.leading, 42)
    }
}

// MARK: - Navigation back

struct NavigationBackButton: View {
    var label: String = "资产"

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button {
            dismiss()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "chevron.left")
                    .appSymbol(.small)
                Text(label)
                    .appFont(.body)
            }
            .foregroundStyle(Color.appPrimaryText)
        }
        .accessibilityLabel("返回")
    }
}

// MARK: - Segmented tabs

struct SegmentedTabs<Item: Hashable>: View {
    let items: [Item]
    let titleProvider: (Item) -> String
    @Binding var selection: Item

    init(items: [Item], selection: Binding<Item>, titleProvider: @escaping (Item) -> String) {
        self.items = items
        self._selection = selection
        self.titleProvider = titleProvider
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        selection = item
                    }
                } label: {
                    Text(titleProvider(item))
                        .appFont(.sectionTitle)
                        .foregroundStyle(
                            selection == item ? Color.appPrimaryText : Color.appSecondaryText
                        )
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 30)
                        .background(
                            selection == item ? Color.appCard : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
