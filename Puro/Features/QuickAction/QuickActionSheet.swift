import SwiftUI
import SwiftData
import Foundation

/// 屏 6（深色稿）：更新余额 / 账户转账半屏弹窗。
struct QuickActionSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Environment(\.displayCurrency) private var money
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]

    @State private var mode: QuickActionMode
    @State private var accountID: UUID?
    @State private var fromID: UUID?
    @State private var toID: UUID?
    @Environment(\.scenePhase) private var phase
    @State private var revealInput = false
    @State private var amountText: String = ""
    @State private var note: String = ""
    @State private var errorMessage: String?

    init(initialMode: QuickActionMode) {
        _mode = State(initialValue: initialMode)
    }

    private var activeAccounts: [AssetAccount] {
        accounts.filter(\.isSettlementCash)
    }

    private var selectedAccount: AssetAccount? {
        activeAccounts.first { $0.id == accountID }
    }

    private var fromAccount: AssetAccount? {
        activeAccounts.first { $0.id == fromID }
    }

    private var toAccount: AssetAccount? {
        activeAccounts.first { $0.id == toID }
    }

    private var amount: Double {
        Double(amountText) ?? 0
    }

    var body: some View {
        VStack(spacing: 12) {
            SegmentedTabs(items: QuickActionMode.allCases, selection: $mode) { $0.title }
                .padding(.top, 12)

            ScrollView {
                VStack(spacing: 14) {
                    if activeAccounts.isEmpty || (mode == .transfer && activeAccounts.count < 2) {
                        Text(mode == .transfer ? "转账需要两笔可用的流动资金。" : "请先新增流动资金。")
                            .appFont(.subheadline)
                            .foregroundStyle(Color.appSecondaryText)
                    }
                    if mode == .updateBalance {
                        accountMenu
                    } else {
                        transferRow(title: "转出", selection: $fromID)
                        transferRow(title: "转入", selection: $toID)
                    }

                    amountView
                    changeSummary
                    noteField

                    if let errorMessage {
                        Text(errorMessage)
                            .appFont(.footnote)
                            .foregroundStyle(Color.appNegative)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, 4)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)

            CustomKeypadView(text: $amountText)

            saveButton
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
        .background(Color.appBackground)
        .onAppear(perform: setupDefaults)
        .onChange(of: phase) { _, value in if value != .active { revealInput = false } }
        .onChange(of: mode) { revealInput = false }
        .onChange(of: hidden) { revealInput = false }
    }

    // MARK: Account pickers

    private var accountMenu: some View {
        Menu {
            ForEach(activeAccounts) { account in
                Button {
                    accountID = account.id
                } label: {
                    Text(hidden ? account.name : "\(account.name)  \(money.formatted(account.balance))")
                }
            }
        } label: {
            let selectedAccount = self.selectedAccount
            HStack(spacing: 12) {
                if let selectedAccount, selectedAccount.category == .liquid {
                    InstitutionIcon(account: selectedAccount)
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .frame(width: 34, height: 34)
                        .overlay(
                            Image(systemName: selectedAccount?.symbolName ?? "building.columns.fill")
                                .appSymbol(.small)
                                .foregroundStyle(accent)
                        )
                }

                accountLabel(selectedAccount)

                Image(systemName: "chevron.down")
                    .appSymbol(.disclosure)
                    .foregroundStyle(Color.appTertiaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func transferRow(title: String, selection: Binding<UUID?>) -> some View {
        let account = activeAccounts.first { $0.id == selection.wrappedValue }
        return Menu {
            ForEach(activeAccounts) { item in
                Button {
                    selection.wrappedValue = item.id
                } label: {
                    Text(hidden ? item.name : "\(item.name)  \(money.formatted(item.balance))")
                }
            }
        } label: {
            HStack(spacing: 12) {
                Text(title)
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
                    .fixedSize(horizontal: true, vertical: false)

                accountLabel(account)

                Image(systemName: "chevron.down")
                    .appSymbol(.disclosure)
                    .foregroundStyle(Color.appTertiaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    @ViewBuilder private func accountLabel(_ account: AssetAccount?) -> some View {
        let name = Text(account?.name ?? "选择账户")
            .appFont(.listTitle)
            .foregroundStyle(Color.appPrimaryText)
        if let account {
            ValueRow(label: name, value: AmountText(value: account.balance, style: .subtotal))
        } else {
            name.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Amount

    private var amountView: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(money.inputPrefix)
                    .appFont(.title)
                    .foregroundStyle(Color.appPrimaryText)
                    .fixedSize()
                AmountLabel(text: displayAmount, style: .hero)
                    .environment(\.reviewingAmounts, revealInput)
                    .foregroundStyle(Color.appPrimaryText)
                RoundedRectangle(cornerRadius: 1)
                    .fill(accent)
                    .frame(width: 2, height: 36)
                if hidden {
                    Button { revealInput.toggle() } label: {
                        Image(systemName: revealInput ? "eye" : "eye.slash")
                            .appSymbol(.toolbar)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(revealInput ? "隐藏输入金额" : "仅显示输入金额")
                }
            }
            ConvertedAmountHint(cny: amount)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var displayAmount: String {
        guard !amountText.isEmpty else { return "0" }
        let parts = amountText.components(separatedBy: ".")
        let integer = Double(parts[0]) ?? 0
        let grouped = MoneyFormat.grouped(integer)
        if parts.count > 1 {
            return "\(grouped).\(parts[1])"
        }
        return grouped
    }

    @ViewBuilder
    private var changeSummary: some View {
        if mode == .updateBalance, let account = selectedAccount, !amountText.isEmpty {
            let delta = amount - account.balance
            ChangeChip(
                text: "较上次 \(money.formatted(delta, signed: true))",
                tint: delta >= 0 ? .appPositive : .appNegative
            )
        }
    }

    private var noteField: some View {
        TextField("备注（可选）", text: $note)
            .appFont(.subheadline)
            .foregroundStyle(Color.appPrimaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Save

    private var saveButton: some View {
        Button(action: save) {
            Text(mode == .updateBalance ? "保存更新" : "确认转账")
                .appFont(.primaryButton)
                .foregroundStyle(onAccent)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
                .background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func save() {
        errorMessage = nil
        do {
            switch mode {
            case .updateBalance:
                guard let account = selectedAccount else {
                    errorMessage = "请选择账户"
                    return
                }
                guard let amount = Double(amountText), amount >= 0, amount.isFinite else {
                    errorMessage = "请填写有效的金额"
                    return
                }
                try LedgerEngine.updateBalance(
                    account: account,
                    to: amount,
                    note: note,
                    context: context
                )
            case .transfer:
                guard let from = fromAccount, let to = toAccount else {
                    errorMessage = "请选择转出与转入账户"
                    return
                }
                guard from.id != to.id else {
                    errorMessage = "转出与转入账户不能相同"
                    return
                }
                try LedgerEngine.transfer(
                    from: from,
                    to: to,
                    amount: amount,
                    note: note,
                    context: context
                )
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setupDefaults() {
        let liquid = activeAccounts
        if accountID == nil {
            accountID = liquid.first?.id
        }
        if fromID == nil {
            fromID = liquid.first?.id
        }
        if toID == nil {
            toID = liquid.first(where: { $0.id != fromID })?.id
        }
    }
}
