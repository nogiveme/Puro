import SwiftUI

struct CurrencyLabel: View {
    let currency: AppCurrency

    var body: some View {
        HStack(spacing: 7) {
            Text(currency.rawValue)
            Image(currency.flagAssetName)
                .renderingMode(.original)
                .resizable()
                .frame(width: 24, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.12)))
                .accessibilityHidden(true)
        }
    }
}

struct CurrencySelectionView: View {
    @Binding var currency: AppCurrency
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var fontSize
    @Environment(\.appAccent) private var accent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("选择显示币种").appFont(.footnote).foregroundStyle(Color.appSecondaryText)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(AppCurrency.allCases) { item in
                        choice(item)
                    }
                }
                Text("按参考汇率换算显示金额，账本始终使用人民币。")
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
            }
            .padding(Theme.Spacing.screen)
        }
        .appScreenBackground()
        .navigationTitle("主币种")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: fontSize >= .xxLarge ? 1 : 2)
    }

    private func choice(_ item: AppCurrency) -> some View {
        let selected = item == currency
        return Button {
            currency = item
            dismiss()
        } label: {
            HStack(spacing: 7) {
                CurrencyLabel(currency: item).appFont(.listTitle)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                }
            }
            .minimumScaleFactor(0.85)
            .lineLimit(1)
            .foregroundStyle(Color.appPrimaryText)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 16).stroke(accent, lineWidth: 1) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title + " " + item.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct FontSelectionView: View {
    @Binding var fontSize: AppFontSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("净资产").appFont(.largeTitle).foregroundStyle(Color.appSecondaryText)
                    AmountText(value: 428_650, style: .hero)
                    ValueRow(
                        label: Text("投资").appFont(.listTitle),
                        value: AmountText(value: 85_200, style: .row)
                    )
                    Text("示例金额").appFont(.footnote).foregroundStyle(Color.appSecondaryText)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCardStyle()
                Text("选择字号").appFont(.footnote).foregroundStyle(Color.appSecondaryText)
                SettingsCard {
                    ForEach(AppFontSize.allCases, id: \.self) { item in
                        Button { fontSize = item } label: {
                            HStack {
                                Text(item.title)
                                Spacer()
                                if fontSize == item { Image(systemName: "checkmark.circle.fill") }
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(item == fontSize ? .isSelected : [])
                        if item != AppFontSize.allCases.last { Divider() }
                    }
                }
            }
            .padding(Theme.Spacing.screen)
        }
        .appScreenBackground()
        .navigationTitle("字体大小")
        .navigationBarTitleDisplayMode(.inline)
    }
}
