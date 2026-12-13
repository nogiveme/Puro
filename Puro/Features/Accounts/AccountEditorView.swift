import SwiftUI
import SwiftData
import Foundation

/// 以 sheet 呈现的新增/编辑目标。
struct AccountEditorTarget: Identifiable {
    let id = UUID()
    let category: AssetCategory
    let account: AssetAccount?
}

/// 账户新建 / 编辑 / 归档表单。
struct AccountEditorView: View {
    let category: AssetCategory
    let account: AssetAccount?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Query(sort: \AssetAccount.sortOrder) private var allAccounts: [AssetAccount]
    @Query(sort: \AssetGroup.sortOrder) private var groups: [AssetGroup]

    @State private var name: String
    @State private var institution: String
    @State private var ticker: String
    @State private var subType: InvestmentSubType
    @State private var balanceText: String
    @State private var costText: String
    @State private var sharesText: String
    @State private var groupName: String
    @State private var errorMessage: String?
    @State private var showArchiveConfirm = false

    init(category: AssetCategory, account: AssetAccount?) {
        self.category = category
        self.account = account
        _name = State(initialValue: account?.name ?? "")
        _institution = State(initialValue: account?.institution ?? "")
        _ticker = State(initialValue: account?.ticker ?? "")
        _subType = State(
            initialValue: account?.subType ?? (category == .investment ? .stock : .other)
        )
        _balanceText = State(initialValue: MoneyFormat.editableNumber(account?.balance ?? 0))
        _costText = State(initialValue: MoneyFormat.editableNumber(account?.costBasis ?? 0))
        _sharesText = State(initialValue: MoneyFormat.editableNumber(account?.shares ?? 0))
        _groupName = State(initialValue: account?.groupName ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    identityCard
                    balanceCard
                    if category == .investment {
                        investmentCard
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appNegative)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if account != nil {
                        archiveButton
                    }
                }
                .padding(.horizontal, Theme.Spacing.screen)
                .padding(.vertical, 16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .appScreenBackground()
            .navigationTitle(account == nil ? "新增\(category.title)" : "编辑账户")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.appBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        dismiss()
                    }
                    .foregroundStyle(Color.appSecondaryText)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        save()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(accent)
                }
            }
            .confirmationDialog(
                "归档后不再计入净资产，历史快照保持不变。",
                isPresented: $showArchiveConfirm,
                titleVisibility: .visible
            ) {
                Button("归档账户", role: .destructive) {
                    archive()
                }
                Button("取消", role: .cancel) {}
            }
        }
        .tint(accent)
    }

    // MARK: Cards

    private var identityCard: some View {
        VStack(spacing: 12) {
            labeledField("账户名称", text: $name, placeholder: "例如 招商银行储蓄卡")

            if category == .investment {
                labeledField("标的代码", text: $ticker, placeholder: "例如 600519")
                subtypePicker
            } else {
                labeledField(institutionLabel, text: $institution, placeholder: "选填")
            }

            groupField
        }
        .padding(14)
        .appCardStyle(radius: 16)
    }

    private var groupField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("分组")
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)
            Menu {
                Button("不分组") { groupName = "" }
                ForEach(groups) { group in
                    Button(group.name) { groupName = group.name }
                }
            } label: {
                HStack {
                    Text(groupName.isEmpty ? "不分组" : groupName)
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

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(balanceTitle)
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)
            HStack(spacing: 4) {
                Text("¥")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.appSecondaryText)
                TextField("0", text: $balanceText)
                    .keyboardType(.decimalPad)
                    .font(.appNumber(17, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardStyle(radius: 16)
    }

    private var investmentCard: some View {
        VStack(spacing: 12) {
            decimalField("持仓成本", text: $costText, prefix: "¥")
            decimalField("持仓份额", text: $sharesText, prefix: "份")
            Text("填写份额后，下拉刷新会用实时价格更新市值")
                .font(.system(size: 11))
                .foregroundStyle(Color.appTertiaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .appCardStyle(radius: 16)
    }

    private var subtypePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("投资类别")
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)
            Picker("投资类别", selection: $subType) {
                ForEach(InvestmentSubType.allCases) { type in
                    Text(type.title).tag(type)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var archiveButton: some View {
        Button {
            showArchiveConfirm = true
        } label: {
            Text("归档账户")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.appNegative)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(
                    Color.appCard,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    // MARK: Field helpers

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
                .textInputAutocapitalization(.never)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func decimalField(
        _ title: String,
        text: Binding<String>,
        prefix: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)
            HStack(spacing: 4) {
                Text(prefix)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.appSecondaryText)
                TextField("0", text: text)
                    .keyboardType(.decimalPad)
                    .font(.appNumber(16, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Labels & defaults

    private var institutionLabel: String {
        switch category {
        case .liquid, .liability: "机构名称"
        case .fixed: "资产类型"
        case .receivable: "说明"
        default: "备注"
        }
    }

    private var balanceTitle: String {
        switch category {
        case .investment: "当前市值"
        case .liability: "待偿还金额"
        case .fixed: "当前估值"
        case .receivable: "待收金额"
        default: "当前余额"
        }
    }

    private var defaultBrandHex: String {
        switch category {
        case .investment: "#6C5CE7"
        case .liquid: "#0A84FF"
        case .fixed: "#10B981"
        case .receivable: "#F59E0B"
        case .liability: "#EF4444"
        }
    }

    private var defaultSymbolName: String {
        if category == .investment {
            return subType == .fund ? "chart.pie.fill" : "chart.line.uptrend.xyaxis"
        }
        return category.symbolName
    }

    // MARK: Actions

    private func save() {
        errorMessage = nil
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "请输入账户名称"
            return
        }
        guard let balance = parsedNumber(balanceText), balance >= 0 else {
            errorMessage = "余额格式不正确"
            return
        }
        guard let cost = parsedNumber(costText), cost >= 0 else {
            errorMessage = "成本格式不正确"
            return
        }
        guard let shares = parsedNumber(sharesText), shares >= 0 else {
            errorMessage = "份额格式不正确"
            return
        }

        let trimmedInstitution = institution.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTicker = ticker.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSubType: InvestmentSubType = category == .investment ? subType : .other

        do {
            if let account {
                try LedgerEngine.updateAccount(
                    account: account,
                    name: trimmedName,
                    institution: trimmedInstitution,
                    ticker: trimmedTicker,
                    subType: resolvedSubType,
                    costBasis: cost,
                    shares: shares,
                    newBalance: balance,
                    note: "编辑账户",
                    context: context,
                    groupName: groupName
                )
            } else {
                let nextOrder = (allAccounts
                    .filter { $0.category == category }
                    .map(\.sortOrder)
                    .max() ?? 0) + 1
                let created = AssetAccount(
                    name: trimmedName,
                    category: category,
                    subType: resolvedSubType,
                    ticker: trimmedTicker,
                    institution: trimmedInstitution,
                    symbolName: defaultSymbolName,
                    brandHex: defaultBrandHex,
                    balance: balance,
                    costBasis: cost,
                    shares: shares,
                    sortOrder: nextOrder,
                    groupName: groupName
                )
                try LedgerEngine.createAccount(created, context: context)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func archive() {
        guard let account else { return }
        do {
            try LedgerEngine.archive(account: account, context: context)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func parsedNumber(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty { return 0 }
        return Double(cleaned)
    }
}

#Preview {
    AccountEditorView(category: .liquid, account: nil)
        .environment(\.appAccent, AccentTheme.purple.color)
        .modelContainer(PreviewSeeder.previewContainer())
}
