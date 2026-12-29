import SwiftUI

// MARK: - Amount

/// 金额和分配条共用的隐私遮罩，尺寸不依赖真实数值。
struct AmountMask: View {
    var width: CGFloat? = nil
    var tint: Color = .appPrimaryText
    var height: CGFloat = 12

    var body: some View {
        RoundedRectangle(cornerRadius: height / 6, style: .continuous)
            .fill(tint.opacity(0.16))
            .frame(width: width, height: height)
    }
}

extension EnvironmentValues {
    /// 仅限用户主动选择的本次核对或输入，不写入全局金额开关。
    @Entry var reviewingAmounts: Bool = false
}

private struct AmountPrivacy: ViewModifier {
    @Environment(\.reviewingAmounts) private var reviewing
    @AppStorage(SettingsKey.amountsHidden) private var concealed = false
    let width: CGFloat
    let alignment: Alignment
    let forceHidden: Bool
    let tint: Color
    let large: Bool

    func body(content: Content) -> some View {
        let masked = forceHidden || (concealed && !reviewing)
        content
            .opacity(masked ? 0 : 1)
            .accessibilityHidden(masked)
            .frame(minWidth: width, alignment: alignment)
            .overlay(alignment: alignment) {
                if masked {
                    AmountMask(width: width, tint: tint, height: large ? 24 : 12)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("金额已隐藏")
                        .allowsHitTesting(false)
                }
            }
            .transaction { if masked { $0.animation = nil } }
            .privacySensitive()
    }
}

extension View {
    func privateAmount(width: CGFloat = 76, alignment: Alignment = .trailing,
                       hidden: Bool = false, tint: Color = .appPrimaryText, large: Bool = false) -> some View {
        modifier(AmountPrivacy(width: width, alignment: alignment, forceHidden: hidden, tint: tint, large: large))
    }
}

/// 已有金额仅在用户主动编辑该字段时显示，失焦或离开前台重新遮挡。
private struct PrivateAmountField: ViewModifier {
    @AppStorage(SettingsKey.amountsHidden) private var concealed = false
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing: Bool
    let hasValue: Bool
    let alignment: Alignment

    func body(content: Content) -> some View {
        let masked = concealed && hasValue && (!editing || phase != .active)
        content
            .focused($editing)
            .opacity(masked ? 0 : 1)
            .accessibilityHidden(masked)
            .overlay(alignment: alignment) {
                if masked {
                    Button { editing = true } label: {
                        AmountMask(width: 76)
                            .frame(maxWidth: .infinity, alignment: alignment)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("显示并编辑金额")
                }
            }
            .onChange(of: phase) { _, value in
                if value != .active && concealed { editing = false }
            }
            .privacySensitive()
    }
}

extension View {
    func privateAmountField(_ text: String, alignment: Alignment = .leading) -> some View {
        modifier(PrivateAmountField(hasValue: !text.isEmpty, alignment: alignment))
    }
}

struct AmountText: View {
    @Environment(\.displayCurrency) private var money
    let value: Double
    let style: AmountStyle
    var hidden: Bool = false
    var signed: Bool = false
    var alignment: Alignment? = nil

    var body: some View {
        AmountLabel(text: money.formatted(value, signed: signed), style: style, hidden: hidden, alignment: alignment)
            .foregroundStyle(Color.appPrimaryText)
    }
}

struct AmountLabel: View {
    let text: String
    let style: AmountStyle
    var hidden: Bool = false
    var alignment: Alignment? = nil

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).appNumber(style).fixedSize()
            if style == .hero {
                Text(text).appFont(.title).monospacedDigit().fixedSize()
            }
            Text(text).appNumber(style == .hero ? .row : style)
                .fixedSize(horizontal: false, vertical: true)
        }
        .privateAmount(width: style == .hero ? 152 : 76,
                       alignment: alignment ?? (style == .hero ? .leading : .trailing),
                       hidden: hidden, large: style == .hero)
    }
}

struct ChangeChip: View {
    @AppStorage(SettingsKey.amountsHidden) private var concealed = false
    let text: String
    let tint: Color
    var compact = false
    var percent: String? = nil

    var body: some View {
        let color = concealed ? Color.appSecondaryText : tint
        HStack(spacing: 8) {
            Text(text)
            if let percent { Text(percent) }
        }
        .appNumber(.change)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(color)
        .opacity(concealed ? 0 : 1)
        .accessibilityHidden(concealed)
        .frame(minWidth: percent == nil ? 50 : 102)
        .padding(.horizontal, compact ? 4 : 8)
        .padding(.vertical, 4)
        .frame(width: compact ? 78 : nil)
        .overlay {
            if concealed {
                HStack(spacing: 12) {
                    AmountMask(width: 48, tint: color)
                    if percent != nil { AmountMask(width: 40, tint: color) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("变化已隐藏")
                .allowsHitTesting(false)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: compact ? 8 : 24)
                .fill(color.opacity(0.14))
                .frame(width: concealed && !compact ? (percent == nil ? 66 : 118) : nil)
        }
        .transaction { if concealed { $0.animation = nil } }
        .privacySensitive()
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
                label: Text(customTitle ?? category.overviewTitle)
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
