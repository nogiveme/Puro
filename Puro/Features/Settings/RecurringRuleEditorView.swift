import SwiftUI
import SwiftData
import Foundation

struct RecurringRuleTarget: Identifiable {
    let id = UUID()
    let rule: RecurringRule?
}

/// 自动记账规则新建 / 编辑。
struct RecurringRuleEditorView: View {
    let rule: RecurringRule?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Environment(\.displayCurrency) private var money
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]

    @State private var title: String
    @State private var amountText: String
    @State private var isIncome: Bool
    @State private var category: AssetCategory
    @State private var frequency: RecurringFrequency
    @State private var dayOfMonth: Int
    @State private var accountID: UUID?
    @State private var isEnabled: Bool
    @State private var errorMessage: String?

    init(rule: RecurringRule?) {
        self.rule = rule
        _title = State(initialValue: rule?.title ?? "")
        _amountText = State(
            initialValue: rule.map { MoneyFormat.editableNumber(abs($0.amount)) } ?? ""
        )
        _isIncome = State(initialValue: (rule?.amount ?? 0) >= 0)
        _category = State(initialValue: rule?.category ?? .liquid)
        _frequency = State(initialValue: rule?.frequency ?? .monthly)
        _dayOfMonth = State(initialValue: rule?.dayOfMonth ?? 1)
        _accountID = State(initialValue: rule?.accountID)
        _isEnabled = State(initialValue: rule?.isEnabled ?? true)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    identityCard
                    scheduleCard
                    if let errorMessage {
                        Text(errorMessage)
                            .appFont(.footnote)
                            .foregroundStyle(Color.appNegative)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, Theme.Spacing.screen)
                .padding(.vertical, 16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .appScreenBackground()
            .navigationTitle(rule == nil ? "新建规则" : "编辑规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.appBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(Color.appSecondaryText)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .appFont(.primaryButton)
                        .foregroundStyle(accent)
                }
            }
        }
        .tint(accent)
        .onAppear {
            if let rule, rule.accountID == nil, accountID == nil {
                accountID = RecurringEngine.targetAccount(for: rule, in: accounts)?.id
            }
        }
        .onChange(of: category) { _, _ in accountID = nil }
    }

    // MARK: Cards

    private var identityCard: some View {
        VStack(spacing: 12) {
            labeledField("规则名称", text: $title, placeholder: "例如 工资入账")

            VStack(alignment: .leading, spacing: 6) {
                Text("收支类型")
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
                Picker("收支类型", selection: $isIncome) {
                    Text("收入").tag(true)
                    Text("支出").tag(false)
                }
                .pickerStyle(.segmented)
                .clipShape(Theme.segmentShape)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("金额")
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
                HStack(spacing: 4) {
                    Text(money.inputPrefix)
                        .appFont(.sectionTitle)
                        .foregroundStyle(Color.appSecondaryText)
                    TextField("0", text: $amountText)
                        .accessibilityLabel("金额，人民币")
                        .keyboardType(.decimalPad)
                        .privateAmountField(amountText)
                        .appNumber(.row)
                        .foregroundStyle(Color.appPrimaryText)
                }
                ConvertedAmountHint(cny: parsedAmount)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("分类")
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
                Picker("分类", selection: $category) {
                    ForEach(AssetCategory.allCases.filter { !$0.isLiability && $0 != .receivable }) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("关联账户")
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
                Menu {
                    ForEach(activeAccounts) { account in
                        Button(displayName(account)) { accountID = account.id }
                    }
                } label: {
                    HStack {
                        Text(selectedAccount.map { displayName($0) } ?? "请选择关联账户")
                            .appFont(.subheadline)
                            .foregroundStyle(Color.appPrimaryText)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .appSymbol(.disclosure)
                            .foregroundStyle(Color.appTertiaryText)
                    }
                }
                .disabled(activeAccounts.isEmpty)
                if activeAccounts.isEmpty {
                    Text("此分类暂无可用账户，请先添加账户或更换分类。")
                        .appFont(.footnote)
                        .foregroundStyle(Color.appSecondaryText)
                } else if let rule, rule.accountID != accountID || rule.needsAccountSelection {
                    Text("更换关联账户后从下一个周期执行，之前的到期项目需手动核对。")
                        .appFont(.footnote)
                        .foregroundStyle(Color.appSecondaryText)
                }
            }
        }
        .padding(14)
        .appCardStyle(radius: 16)
    }

    private var scheduleCard: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("执行周期")
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
                Picker("执行周期", selection: $frequency) {
                    ForEach(RecurringFrequency.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if frequency == .monthly {
                Stepper(value: $dayOfMonth, in: 1...28) {
                    HStack {
                        Text("每月执行日")
                            .appFont(.subheadline)
                            .foregroundStyle(Color.appPrimaryText)
                        Spacer()
                        Text("\(dayOfMonth) 日")
                            .appNumber(.subtotal)
                            .foregroundStyle(Color.appSecondaryText)
                    }
                }
            }

            HStack {
                Text("启用规则")
                    .appFont(.subheadline)
                    .foregroundStyle(Color.appPrimaryText)
                Spacer()
                Toggle("启用规则", isOn: $isEnabled)
                    .labelsHidden()
                    .tint(accent)
            }
        }
        .padding(14)
        .appCardStyle(radius: 16)
    }

    // MARK: Helpers

    private var activeAccounts: [AssetAccount] {
        accounts.filter { !$0.isArchived && $0.customCategoryID == nil && category != .receivable && $0.categoryRaw == category.rawValue }
    }

    private var selectedAccount: AssetAccount? {
        guard let accountID else { return nil }
        let found = activeAccounts.filter { $0.id == accountID }
        return found.count == 1 ? found.first : nil
    }

    private func displayName(_ account: AssetAccount) -> String {
        guard activeAccounts.contains(where: { $0.name == account.name && $0.id != account.id }) else {
            return account.name
        }
        let suffix = String(account.id.uuidString.prefix(4))
        return "\(account.name) · \(account.displaySubtitle) · \(suffix)"
    }

    private func labeledField(
        _ title: String,
        text: Binding<String>,
        placeholder: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            TextField(placeholder, text: text)
                .appFont(.body)
                .foregroundStyle(Color.appPrimaryText)
                .autocorrectionDisabled()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var parsedAmount: Double? {
        let cleaned = amountText
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        return Double(cleaned)
    }

    private func save() {
        errorMessage = nil
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorMessage = "请输入规则名称"
            return
        }
        guard let value = parsedAmount, value.isFinite, value > 0 else {
            errorMessage = "请输入大于 0 的金额"
            return
        }
        guard let account = selectedAccount, !account.category.isLiability else {
            errorMessage = "请选择此分类中的有效账户"
            return
        }
        let amount = isIncome ? value : -value

        if let rule {
            if rule.accountID != account.id || rule.needsAccountSelection ||
                rule.frequency != frequency || rule.dayOfMonth != dayOfMonth {
                rule.nextRunDate = nextRunDate()
                rule.reviewDueAt = nil
            }
            if rule.amount != amount { rule.reviewDueAt = nil }
            rule.title = trimmedTitle
            rule.amount = amount
            rule.categoryRaw = category.rawValue
            rule.frequencyRaw = frequency.rawValue
            rule.dayOfMonth = dayOfMonth
            rule.accountName = account.name
            rule.accountID = account.id
            rule.needsAccountSelection = false
            rule.isEnabled = isEnabled
        } else {
            let created = RecurringRule(
                title: trimmedTitle,
                amount: amount,
                category: category,
                frequency: frequency,
                dayOfMonth: dayOfMonth,
                isEnabled: isEnabled,
                nextRunDate: nextRunDate(),
                accountName: account.name,
                accountID: account.id
            )
            context.insert(created)
        }
        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            errorMessage = "保存失败，请重试。"
        }
    }

    private func nextRunDate() -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        switch frequency {
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: today) ?? today
        case .weekly:
            return calendar.date(byAdding: .day, value: 7, to: today) ?? today
        case .monthly:
            var components = calendar.dateComponents([.year, .month], from: today)
            components.day = min(max(dayOfMonth, 1), 28)
            let candidate = calendar.date(from: components) ?? today
            if candidate <= today {
                return calendar.date(byAdding: .month, value: 1, to: candidate) ?? candidate
            }
            return candidate
        case .yearly:
            return calendar.date(byAdding: .year, value: 1, to: today) ?? today
        }
    }
}

#Preview {
    RecurringRuleEditorView(rule: nil)
        .modelContainer(PreviewSeeder.previewContainer())
}
