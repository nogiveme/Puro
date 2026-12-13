import SwiftUI
import SwiftData

/// 自动记账规则列表（Phase 2：查看、启停、手动补记；新建/编辑在 Phase 4）。
struct RecurringRulesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \RecurringRule.title) private var rules: [RecurringRule]

    @State private var errorMessage: String?
    @State private var appliedCount: Int?
    @Environment(\.appAccent) private var accent

    private var dueRuleCount: Int {
        rules.filter { $0.isEnabled && $0.nextRunDate <= Date() }.count
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SectionCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(rules) { rule in
                            row(rule)
                            if rule.id != rules.last?.id {
                                SettingsDivider()
                            }
                        }
                        if rules.isEmpty {
                            Text("还没有自动记账规则")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.appSecondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 36)
                        }
                    }
                }

                Button {
                    runDueRules()
                } label: {
                    Text(dueRuleCount > 0 ? "立即补记 \(dueRuleCount) 条到期规则" : "立即检查到期规则")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(
                            dueRuleCount > 0 ? accent : Color.appSecondaryText,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(rules.isEmpty)

                if let appliedCount {
                    Text(appliedCount > 0 ? "本次补记 \(appliedCount) 条流水" : "没有需要补记的规则")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appSecondaryText)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appNegative)
                }

                Text("规则会在每次启动 App 时自动补记；Phase 4 支持新建与编辑规则。")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appTertiaryText)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .appScreenBackground()
        .navigationTitle("自动记账与提醒")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton(label: "设置")
            }
        }
    }

    private func row(_ rule: RecurringRule) -> some View {
        let tint = rule.amount >= 0 ? Color.appPositive : Color.appNegative
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(rule.category.tint)
                .frame(width: 30, height: 30)
                .overlay(
                    Image(systemName: rule.amount >= 0 ? "arrow.down.left" : "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(rule.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.appPrimaryText)
                Text("\(rule.frequency.title) · 下次 \(MoneyFormat.monthDay(rule.nextRunDate))")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)
            }

            Spacer(minLength: 8)

            Text(MoneyFormat.currency(rule.amount, signed: true))
                .font(.appNumber(14, weight: .semibold))
                .foregroundStyle(tint)

            Toggle(
                "启用",
                isOn: Binding(
                    get: { rule.isEnabled },
                    set: { newValue in
                        rule.isEnabled = newValue
                        try? context.save()
                    }
                )
            )
            .labelsHidden()
            .tint(accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func runDueRules() {
        errorMessage = nil
        appliedCount = nil
        do {
            appliedCount = try RecurringEngine.applyDueRules(context: context)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    NavigationStack {
        RecurringRulesView()
    }
    .modelContainer(PreviewSeeder.previewContainer())
}
