import SwiftUI
import SwiftData

/// 自动记账规则列表：查看、启停、新建/编辑、删除与手动补记。
struct RecurringRulesView: View {
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @Environment(\.displayCurrency) private var money
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Query(sort: \RecurringRule.title) private var rules: [RecurringRule]
    @Query private var accounts: [AssetAccount]

    @State private var editorTarget: RecurringRuleTarget?
    @State private var deleteTarget: RecurringRule?
    @State private var isShowingDelete = false
    @State private var errorMessage: String?
    @State private var appliedCount: Int?
    @State private var reviewTarget: RecurringRule?
    @State private var reviewDate: Date?
    @State private var showReview = false

    var body: some View {
        let now = Date()
        let dueRuleCount = rules.filter {
            $0.isEnabled && $0.nextRunDate <= now && $0.reviewDueAt == nil &&
            RecurringEngine.targetAccount(for: $0, in: accounts) != nil
        }.count
        ScrollView {
            VStack(spacing: 14) {
                SectionCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(rules) { rule in
                            row(rule)
                            if rule.isEnabled, let date = rule.reviewDueAt {
                                Button("同日同账户已有同额付款，核对本期") {
                                    reviewTarget = rule
                                    reviewDate = date
                                    showReview = true
                                }
                                .appFont(.footnote)
                                .foregroundStyle(accent)
                                .padding(.bottom, 12)
                            }
                            if rule.id != rules.last?.id {
                                SettingsDivider()
                            }
                        }
                        if rules.isEmpty {
                            Text("还没有自动记账规则，点右上角 + 新建")
                                .appFont(.subheadline)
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
                        .appFont(.primaryButton)
                        .foregroundStyle(dueRuleCount > 0 ? onAccent : Color.appCard)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 46)
                        .background(
                            dueRuleCount > 0 ? accent : Color.appSecondaryText,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(rules.isEmpty)

                if let appliedCount {
                    Text(appliedCount > 0 ? "本次补记 \(appliedCount) 条流水" : "本次未新增流水")
                        .appFont(.footnote)
                        .foregroundStyle(Color.appSecondaryText)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .appFont(.footnote)
                        .foregroundStyle(Color.appNegative)
                }

                Text("启动时自动补记。未关联账户或本期需要核对的规则会暂停。点规则行可编辑。")
                    .appFont(.footnote)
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
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editorTarget = RecurringRuleTarget(rule: nil)
                } label: {
                    Image(systemName: "plus")
                        .appSymbol(.toolbar)
                        .foregroundStyle(accent)
                }
                .accessibilityLabel("新建规则")
            }
        }
        .sheet(item: $editorTarget) { target in
            RecurringRuleEditorView(rule: target.rule)
                .presentationDetents([.large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
        .confirmationDialog(
            "确认这期是否已记录",
            isPresented: $showReview,
            titleVisibility: .visible
        ) {
            Button("已记过，跳过本期") { resolve(.skip) }
            Button("另一笔，单独补记") { resolve(.recordSeparately) }
            Button("稍后核对", role: .cancel) {}
        } message: {
            if let rule = reviewTarget, let date = reviewDate {
                let amount = amountsHidden ? "金额已隐藏" : money.formatted(rule.amount, signed: true)
                Text("\(rule.title) · \(MoneyFormat.monthDay(date)) · \(rule.accountName) · \(amount)。同日已有同额付款，尚未执行本期规则。")
            }
        }
        .confirmationDialog(
            "删除后不再自动执行，已生成的流水会保留。",
            isPresented: $isShowingDelete,
            titleVisibility: .visible
        ) {
            Button("删除规则", role: .destructive) { deleteRule() }
            Button("取消", role: .cancel) {
                deleteTarget = nil
                isShowingDelete = false
            }
        }
    }

    private func row(_ rule: RecurringRule) -> some View {
        let tint = amountsHidden ? Color.appSecondaryText : (rule.amount >= 0 ? .appPositive : .appNegative)
        let account = RecurringEngine.targetAccount(for: rule, in: accounts)
        return HStack(spacing: 12) {
            Button {
                editorTarget = RecurringRuleTarget(rule: rule)
            } label: {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(rule.category.colors.tile)
                        .frame(width: 30, height: 30)
                        .overlay(
                            Image(systemName: rule.amount >= 0 ? "arrow.down.left" : "arrow.up.right")
                                .appSymbol(.disclosure)
                                .foregroundStyle(rule.category.colors.onTile)
                        )

                    let details = VStack(alignment: .leading, spacing: 2) {
                        Text(rule.title)
                            .appFont(.listTitle)
                            .foregroundStyle(Color.appPrimaryText)
                        Text("\(rule.frequency.title) · 下次 \(MoneyFormat.monthDay(rule.nextRunDate))")
                            .appFont(.footnote)
                            .foregroundStyle(Color.appSecondaryText)
                        Text(account?.name ?? "需重新选择关联账户")
                            .appFont(.footnote)
                            .foregroundStyle(account == nil ? Color.appNegative : Color.appSecondaryText)
                    }

                    ValueRow(
                        label: details,
                        value: AmountLabel(text: money.formatted(rule.amount, signed: true), style: .row)
                            .foregroundStyle(tint)
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle(
                "启用",
                isOn: Binding(
                    get: { rule.isEnabled && account != nil },
                    set: { newValue in
                        rule.isEnabled = newValue
                        do { try context.save() }
                        catch { context.rollback(); errorMessage = error.localizedDescription }
                    }
                )
            )
            .labelsHidden()
            .tint(accent)
            .disabled(account == nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contextMenu {
            Button {
                editorTarget = RecurringRuleTarget(rule: rule)
            } label: {
                Label("编辑规则", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deleteTarget = rule
                isShowingDelete = true
            } label: {
                Label("删除规则", systemImage: "trash")
            }
        }
    }

    private func runDueRules() {
        errorMessage = nil
        appliedCount = nil
        do {
            appliedCount = try RecurringEngine.applyDueRules(context: context)
        } catch {
            context.rollback()
            errorMessage = error.localizedDescription
        }
    }

    private func resolve(_ choice: RecurringEngine.ReviewChoice) {
        guard let rule = reviewTarget, let date = reviewDate else { return }
        errorMessage = nil
        appliedCount = nil
        do {
            try RecurringEngine.resolve(rule: rule, dueAt: date, choice: choice, context: context)
            appliedCount = choice == .skip ? 0 : 1
        } catch {
            context.rollback()
            errorMessage = error.localizedDescription
        }
    }

    private func deleteRule() {
        guard let rule = deleteTarget else { return }
        context.delete(rule)
        try? context.save()
        deleteTarget = nil
        isShowingDelete = false
    }
}

#Preview {
    NavigationStack {
        RecurringRulesView()
    }
    .modelContainer(PreviewSeeder.previewContainer())
}
