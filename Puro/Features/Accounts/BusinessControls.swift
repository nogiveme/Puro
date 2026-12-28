import SwiftUI
import SwiftData

struct BusinessPanel<Content: View>: View {
    var title: String = ""
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title)
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
                    .padding(.leading, 5)
            }
            VStack(spacing: 0) {
                content()
            }
            .appFont(.body)
            .foregroundStyle(Color.appPrimaryText)
            .padding(.horizontal, 16)
            .appCardStyle(radius: 18)
        }
    }
}

struct BusinessRow<Content: View>: View {
    let title: String
    var symbol: String = ""
    @ViewBuilder let trailing: () -> Content

    var body: some View {
        HStack(spacing: 12) {
            if !symbol.isEmpty {
                Image(systemName: symbol)
                    .appSymbol(.toolbar)
                    .frame(width: 34, height: 34)
                    .background(Color.appBackground, in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
            }
            Text(title)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            trailing()
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

struct BusinessField: View {
    let title: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        BusinessRow(title: title) {
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...4)
                .autocorrectionDisabled()
                .accessibilityLabel(title)
        }
    }
}

struct BusinessAmountField: View {
    let title: String
    @Binding var text: String
    var optional = false
    var large = false
    @Environment(\.displayCurrency) private var money

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if large {
                Text(title).appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                amount
            } else {
                BusinessRow(title: title) { amount }
            }
            if let value = Double(text) {
                ConvertedAmountHint(cny: value)
            }
        }
    }

    private var amount: some View {
        HStack(spacing: 7) {
            Text(money.inputPrefix)
                .foregroundStyle(large ? Color.appPrimaryText : Color.appSecondaryText)
            TextField(optional ? "选填" : "0.00", text: $text)
                .multilineTextAlignment(large ? .leading : .trailing)
                .keyboardType(.decimalPad)
                .privateAmountField(text, alignment: large ? .leading : .trailing)
                .accessibilityLabel("\(title)，人民币")
        }
        .appNumber(large ? .hero : .row)
        .foregroundStyle(Color.appPrimaryText)
        .privacySensitive()
    }
}

struct BusinessDateRow: View {
    let title: String
    @Binding var date: Date?

    var body: some View {
        BusinessRow(title: title) {
            if let selected = date {
                DatePicker(
                    title, selection: Binding(get: { selected }, set: { date = $0 }),
                    displayedComponents: [.date]
                )
                .labelsHidden()
                .datePickerStyle(.compact)
                Button { date = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.appTertiaryText)
                }
                .accessibilityLabel("清除" + title)
            } else {
                Button("选填") { date = Calendar.current.startOfDay(for: Date()) }
                    .foregroundStyle(Color.appSecondaryText)
                    .accessibilityLabel("添加" + title)
            }
        }
    }
}

struct BusinessCashPicker: View {
    let paying: Bool
    @Binding var selection: UUID?
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Environment(\.displayCurrency) private var money
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    private var choices: [AssetAccount] { accounts.filter(\.isSettlementCash) }

    var body: some View {
        Menu {
            ForEach(choices) { item in
                Button {
                    selection = item.id
                } label: {
                    let amount = hidden ? "" : " " + money.formatted(item.balance)
                    Text(item.name + amount)
                }
            }
        } label: {
            BusinessRow(title: paying ? "付款账户" : "收款账户") {
                if let item = choices.first(where: { $0.id == selection }) {
                    InstitutionIcon(account: item)
                    Text(item.name)
                } else {
                    Text(choices.isEmpty ? "请先新增流动资金" : "请选择")
                        .foregroundStyle(Color.appSecondaryText)
                }
                Image(systemName: "chevron.down")
                    .appSymbol(.disclosure)
                    .foregroundStyle(Color.appTertiaryText)
            }
        }
        .disabled(choices.isEmpty)
    }
}

struct BusinessPrimaryButton: View {
    let title: String
    var symbol = ""
    let action: () -> Void
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent

    var body: some View {
        Button(action: action) {
            HStack {
                if !symbol.isEmpty { Image(systemName: symbol) }
                Text(title)
            }
            .appFont(.primaryButton)
            .foregroundStyle(onAccent)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Spacing.screen)
        .padding(.vertical, 10)
        .background(Color.appBackground)
    }
}

struct BusinessToolbar: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    let save: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: {
                Text("取消")
                    .appFont(.subheadline)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 35)
                    .foregroundStyle(Color.appPrimaryText)
                    .background(Color.appCard, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: save) {
                Text("保存")
                    .appFont(.sectionTitle)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 35)
                    .foregroundStyle(onAccent)
                    .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

struct BusinessSymbol: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .appSymbol(.placeholder)
            .frame(width: 74, height: 74)
            .foregroundStyle(Color.appPrimaryText)
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityHidden(true)
    }
}
