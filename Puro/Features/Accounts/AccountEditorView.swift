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
    @Query(sort: \InvestmentAccount.sortOrder) private var investmentAccounts: [InvestmentAccount]

    @State private var name: String
    @State private var institution: String
    @State private var ticker: String
    @State private var subType: InvestmentSubType
    @State private var balanceText: String
    @State private var costText: String
    @State private var sharesText: String
    @State private var groupName: String
    @State private var investmentAccountName: String
    @State private var selectedSymbol: String
    @State private var selectedBrandHex: String
    @State private var isCustomInstitution: Bool
    @State private var searchModel = InstrumentSearchModel()
    @FocusState private var tickerFocused: Bool
    @State private var showInstitutionPicker = false
    @State private var errorMessage: String?
    @State private var showArchiveConfirm = false

    init(category: AssetCategory, account: AssetAccount?) {
        self.category = category
        self.account = account

        let storedInstitution = account?.institution ?? ""
        _name = State(initialValue: account?.name ?? "")
        _institution = State(initialValue: storedInstitution)
        _ticker = State(initialValue: account?.ticker ?? "")
        _subType = State(
            initialValue: account?.subType ?? (category == .investment ? .stock : .other)
        )
        _balanceText = State(initialValue: MoneyFormat.editableNumber(account?.balance ?? 0))
        _costText = State(initialValue: MoneyFormat.editableNumber(account?.costBasis ?? 0))
        _sharesText = State(initialValue: MoneyFormat.editableNumber(account?.shares ?? 0))
        _groupName = State(initialValue: account?.groupName ?? "")
        _investmentAccountName = State(initialValue: account?.investmentAccountName ?? "")

        let defaultSymbol: String
        if let account {
            defaultSymbol = account.symbolName
        } else if category == .investment {
            defaultSymbol = "chart.line.uptrend.xyaxis"
        } else {
            defaultSymbol = category.symbolName
        }
        _selectedSymbol = State(initialValue: defaultSymbol)
        _selectedBrandHex = State(
            initialValue: account?.brandHex ?? AccountEditorView.defaultBrandHex(for: category)
        )
        let customInstitution = category == .liquid
            && !storedInstitution.isEmpty
            && InstitutionCatalog.preset(named: storedInstitution) == nil
        _isCustomInstitution = State(initialValue: customInstitution)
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
            .navigationTitle(account == nil ? "新增\(category.title)" : "编辑\(category.title)")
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
            .sheet(isPresented: $showInstitutionPicker) {
                InstitutionPickerView(currentName: institution) { selection in
                    applyInstitution(selection)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
            }
        }
        .tint(accent)
    }

    // MARK: Cards

    private var identityCard: some View {
        VStack(spacing: 12) {
            if category == .investment {
                labeledField(
                    "标的名称",
                    text: $name,
                    placeholder: "搜索标的后自动填入"
                )
                tickerSearchField
                investmentAccountField
                subtypePicker
            } else {
                labeledField(
                    "账户名称",
                    text: $name,
                    placeholder: "例如 招商银行储蓄卡"
                )

                if category == .liquid {
                    institutionSelector
                    if isCustomInstitution {
                        labeledField("机构名称", text: $institution, placeholder: "输入机构名称")
                    }
                } else {
                    labeledField(institutionLabel, text: $institution, placeholder: "选填")
                }
            }

            groupField
        }
        .padding(14)
        .appCardStyle(radius: 16)
    }

    // MARK: Investment: ticker search

    private var topSuggestions: [InstrumentSuggestion] {
        Array(searchModel.suggestions.prefix(6))
    }

    private var tickerSearchField: some View {
        let query = ticker
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("标的代码")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)
                Spacer()
                if searchModel.isSearching {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            TextField("输入代码或名称，例如 600519 / 茅台", text: $ticker)
                .font(.system(size: 16))
                .foregroundStyle(Color.appPrimaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($tickerFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    Color.appElevated,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )

            if let quote = searchModel.quote,
               quote.ticker == query.trimmingCharacters(in: .whitespacesAndNewlines) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appPositive)
                    Text("\(quote.name) · 现价 \(MoneyFormat.currency(quote.price, decimals: true))")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appSecondaryText)
                        .lineLimit(1)
                }
            } else if tickerFocused,
                      searchModel.didSearch,
                      !searchModel.isSearching,
                      searchModel.suggestions.isEmpty {
                Text("未找到匹配标的，请检查代码或名称")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appNegative)
            }

            if tickerFocused, !topSuggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(topSuggestions) { suggestion in
                        Button {
                            applySuggestion(suggestion)
                        } label: {
                            suggestionRow(suggestion)
                        }
                        .buttonStyle(.plain)

                        if suggestion.id != topSuggestions.last?.id {
                            Divider()
                                .overlay(Color.appStroke)
                                .padding(.leading, 12)
                        }
                    }
                }
                .background(
                    Color.appElevated,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
        }
        .task(id: query) { [model = searchModel, query] in
            await model.search(query)
        }
        .onChange(of: searchModel.quote) { _, quote in
            guard let quote else { return }
            let normalizedTicker = ticker.trimmingCharacters(in: .whitespacesAndNewlines)
            // 基金兜底行情没有名称（name == ticker），不要覆盖搜索得到的标的名称。
            guard quote.ticker == normalizedTicker, quote.name != quote.ticker else { return }
            name = quote.name
        }
    }

    private func suggestionRow(_ suggestion: InstrumentSuggestion) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(suggestion.code)
                    if !suggestion.marketLabel.isEmpty {
                        Text("· \(suggestion.marketLabel)")
                    }
                }
                .font(.appNumber(11, weight: .regular))
                .foregroundStyle(Color.appSecondaryText)
            }

            Spacer(minLength: 6)

            Text(suggestion.kind == .fund ? "基金" : "股票")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(suggestion.kind == .fund ? AccentTheme.orange.color : AccentTheme.purple.color)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    (suggestion.kind == .fund ? AccentTheme.orange.color : AccentTheme.purple.color)
                        .opacity(0.14),
                    in: Capsule()
                )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func applySuggestion(_ suggestion: InstrumentSuggestion) {
        ticker = suggestion.code
        name = suggestion.name
        subType = suggestion.kind == .fund ? .fund : .stock
        tickerFocused = false
    }

    // MARK: Investment account

    private var investmentAccountField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("投资账户")
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)

            Menu {
                Button("默认账户") { investmentAccountName = "" }
                ForEach(investmentAccounts) { item in
                    Button(item.name) { investmentAccountName = item.name }
                }
            } label: {
                HStack {
                    Text(investmentAccountName.isEmpty ? "默认账户" : investmentAccountName)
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

    // MARK: Liquid: institution selector

    private var institutionSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("机构")
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)

            Button {
                showInstitutionPicker = true
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color(hexString: selectedBrandHex).opacity(0.14))
                        Image(systemName: selectedSymbol.isEmpty ? "building.columns.fill" : selectedSymbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hexString: selectedBrandHex))
                    }
                    .frame(width: 28, height: 28)

                    Text(institution.isEmpty ? "选择机构" : institution)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.appPrimaryText)

                    Spacer()

                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.appTertiaryText)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    Color.appElevated,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func applyInstitution(_ selection: InstitutionSelection) {
        switch selection {
        case .preset(let preset):
            institution = preset.name
            selectedSymbol = preset.symbolName
            selectedBrandHex = preset.brandHex
            isCustomInstitution = false
        case .custom(let customName):
            institution = customName
            selectedSymbol = InstitutionCatalog.fallback.symbolName
            selectedBrandHex = InstitutionCatalog.fallback.brandHex
            isCustomInstitution = true
        }
    }

    // MARK: Shared fields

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
        case .fixed: "资产类型"
        case .receivable: "说明"
        case .liability: "机构名称"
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

    private static func defaultBrandHex(for category: AssetCategory) -> String {
        switch category {
        case .investment: "#6C5CE7"
        case .liquid: "#0A84FF"
        case .fixed: "#10B981"
        case .receivable: "#F59E0B"
        case .liability: "#EF4444"
        }
    }

    // MARK: Actions

    private func save() {
        errorMessage = nil
        let trimmedTicker = ticker.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let autoName = searchModel.suggestions.first(where: { $0.code == trimmedTicker })?.name
            ?? searchModel.quote?.name
        let resolvedName = trimmedName.isEmpty && category == .investment
            ? (autoName ?? trimmedTicker)
            : trimmedName

        guard !resolvedName.isEmpty else {
            errorMessage = category == .investment ? "请选择或输入投资标的" : "请输入账户名称"
            return
        }
        if category == .investment, trimmedTicker.isEmpty {
            errorMessage = "请输入标的代码"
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
        let resolvedSubType: InvestmentSubType = category == .investment ? subType : .other
        let resolvedSymbol: String
        let resolvedBrandHex: String
        if category == .investment {
            resolvedSymbol = resolvedSubType == .fund ? "chart.pie.fill" : "chart.line.uptrend.xyaxis"
            resolvedBrandHex = Self.defaultBrandHex(for: .investment)
        } else {
            resolvedSymbol = selectedSymbol.isEmpty ? category.symbolName : selectedSymbol
            resolvedBrandHex = selectedBrandHex.isEmpty
                ? Self.defaultBrandHex(for: category)
                : selectedBrandHex
        }
        let resolvedInvestmentAccount = category == .investment ? investmentAccountName : ""

        do {
            if let account {
                account.symbolName = resolvedSymbol
                account.brandHex = resolvedBrandHex
                try LedgerEngine.updateAccount(
                    account: account,
                    name: resolvedName,
                    institution: trimmedInstitution,
                    ticker: trimmedTicker,
                    subType: resolvedSubType,
                    costBasis: cost,
                    shares: shares,
                    newBalance: balance,
                    note: "编辑账户",
                    context: context,
                    groupName: groupName,
                    investmentAccountName: resolvedInvestmentAccount
                )
            } else {
                let nextOrder = (allAccounts
                    .filter { $0.category == category }
                    .map(\.sortOrder)
                    .max() ?? 0) + 1
                let created = AssetAccount(
                    name: resolvedName,
                    category: category,
                    subType: resolvedSubType,
                    ticker: trimmedTicker,
                    institution: trimmedInstitution,
                    symbolName: resolvedSymbol,
                    brandHex: resolvedBrandHex,
                    balance: balance,
                    costBasis: cost,
                    shares: shares,
                    sortOrder: nextOrder,
                    groupName: groupName,
                    investmentAccountName: resolvedInvestmentAccount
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
