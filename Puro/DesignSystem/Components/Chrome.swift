import SwiftUI

// MARK: - Amount

/// 统一金额展示，支持隐藏模式（眼睛图标）与正负号。
struct AmountText: View {
    let value: Double
    var size: CGFloat = 44
    var weight: Font.Weight = .bold
    var hidden: Bool = false
    var signed: Bool = false
    var forceDecimals: Bool?

    var body: some View {
        Text(display)
            .font(.appNumber(size, weight: weight))
            .foregroundStyle(Color.appPrimaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .privacySensitive()
    }

    private var display: String {
        if hidden { return "¥••••••" }
        let decimals = forceDecimals ?? MoneyFormat.hasFraction(value)
        return MoneyFormat.currency(value, signed: signed, decimals: decimals)
    }
}

// MARK: - Change chip

struct ChangeChip: View {
    let text: String
    let tint: Color
    var font: Font = .system(size: 12, weight: .semibold)

    var body: some View {
        Text(text)
            .font(font.monospacedDigit())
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

// MARK: - Home category card

struct CategoryCard: View {
    let category: AssetCategory
    let amount: Double
    let share: Double
    let hidden: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            if colorScheme == .dark {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(category.tint)
                    .frame(width: 4)
                    .frame(maxHeight: .infinity)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(category.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)
                Text(category.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appSecondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 4) {
                    if category.isLiability && colorScheme == .light {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.appTertiaryText)
                    }
                    AmountText(value: amount, size: 17, weight: .semibold, hidden: hidden)
                }
                if colorScheme == .dark {
                    ChangeChip(
                        text: MoneyFormat.sharePercent(share),
                        tint: category.tint,
                        font: .system(size: 11, weight: .semibold)
                    )
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardStyle(radius: 18)
    }
}

// MARK: - Settings rows

struct SettingsRow<Trailing: View>: View {
    let symbol: String
    let title: String
    let tint: Color
    private let trailing: Trailing

    init(symbol: String, title: String, tint: Color, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.title = title
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint)
                .frame(width: 30, height: 30)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                )

            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(Color.appPrimaryText)

            Spacer(minLength: 8)

            trailing
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.appTertiaryText)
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
                    .font(.system(size: 15, weight: .semibold))
                Text(label)
                    .font(.system(size: 16))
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
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(
                            selection == item ? Color.appPrimaryText : Color.appSecondaryText
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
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
