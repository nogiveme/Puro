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
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]

    @State private var title: String
    @State private var amountText: String
    @State private var isIncome: Bool
    @State private var category: AssetCategory
    @State private var frequency: RecurringFrequency
    @State private var dayOfMonth: Int
    @State private var accountName: String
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
        _accountName = State(initialValue: rule?.accountName ?? "")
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
                            .font(.system(size: 12))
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
                        .fontWeight(.semibold)
                        .foregroundStyle(accent)
                }
            }
        }
        .tint(accent)
    }

    // MARK: Cards

    private var identityCard: some View {
        VStack(spacing: 12) {
            labeledField("规则名称", text: $title, placeholder: "例如 工资入账")

            VStack(alignment: .leading, spacing: 6) {
                Text("收支类型")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)
                Picker("收支类型", selection: $isIncome) {
                    Text("收入").tag(true)
                    Text("支出").tag(false)
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("金额")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)
                HStack(spacing: 4) {
                    Text("¥")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.appSecondaryText)
                    TextField("0", text: $amountText)
                        .keyboardType(.decimalPad)
                        .font(.appNumber(17, weight: .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("分类")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)
                Picker("分类", selection: $category) {
                    ForEach(AssetCategory.allCases.filter { !$0.isLiability }) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("关联账户")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)
                Menu {
                    Button("按分类自动选择") { accountName = "" }
                    ForEach(activeAccounts) { account in
                        Button(account.name) { accountName = account.name }
                    }
                } label: {
                    HStack {
                        Text(accountName.isEmpty ? "按分类自动选择" : accountName)
                            .font(.system(size: 15))
                            .foregroundStyle(Color.appPrimaryText)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.appTertiaryText)
                    }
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
                    .font(.system(size: 11))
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
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appPrimaryText)
                        Spacer()
                        Text("\(dayOfMonth) 日")
                            .font(.appNumber(14, weight: .semibold))
                            .foregroundStyle(Color.appSecondaryText)
                    }
                }
            }

            HStack {
                Text("启用规则")
                    .font(.system(size: 14))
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
        accounts.filter { !$0.isArchived }
    }

    private func labeledField(
        _ title: String,
        text: Binding<String>,
        placeholder: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)
            TextField(placeholder, text: text)
                .font(.system(size: 16))
                .foregroundStyle(Color.appPrimaryText)
                .autocorrectionDisabled()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save() {
        errorMessage = nil
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorMessage = "请输入规则名称"
            return
        }
        let cleaned = amountText
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value > 0 else {
            errorMessage = "请输入大于 0 的金额"
            return
        }
        let amount = isIncome ? value : -value

        if let rule {
            rule.title = trimmedTitle
            rule.amount = amount
            rule.categoryRaw = category.rawValue
            rule.frequencyRaw = frequency.rawValue
            rule.dayOfMonth = dayOfMonth
            rule.accountName = accountName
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
                accountName: accountName
            )
            context.insert(created)
        }
        try? context.save()
        dismiss()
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
        .environment(\.appAccent, AccentTheme.purple.color)
        .modelContainer(PreviewSeeder.previewContainer())
}
