import SwiftUI
import SwiftData
import Foundation

/// 以 sheet 呈现的新增/编辑目标。
struct AccountEditorTarget: Identifiable {
    let id = UUID()
    let category: AssetCategory
    let account: AssetAccount?
    var initialGroupID: UUID? = nil
    var cardSelection: CardSelection? = nil
}

/// 账户新建 / 编辑 / 归档表单。
struct AccountEditorView: View {
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    let category: AssetCategory
    let account: AssetAccount?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Environment(\.displayCurrency) private var money
    @Query(sort: \AssetAccount.sortOrder) private var allAccounts: [AssetAccount]
    @Query(sort: \InvestmentAccount.sortOrder) private var investmentAccounts: [InvestmentAccount]

    @State private var name: String
    @State private var investmentAlias: String
    @State private var openedAlias: String?
    @State private var institution: String
    @State private var ticker: String
    @State private var subType: InvestmentSubType
    @State private var balanceText: String
    @State private var costText: String
    @State private var sharesText: String
    let customCategoryID: UUID?
    let newCreditCard: Bool
    private let walletSection: WalletSection?
    @State private var groupID: UUID?
    @State private var groupChosen = false
    @State private var needsGroupSelection = false
    @State private var openedGroupID: UUID?
    @State private var openedGroupName: String
    @State private var investmentAccountID: UUID?
    @State private var cardSelection: CardSelection?
    @State private var editCard = false
    @State private var duplicateWarning = ""
    @State private var confirmDuplicate = false
    @State private var investmentAccountName: String
    @State private var selectedSymbol: String
    @State private var selectedBrandHex: String
    @State private var isCustomInstitution: Bool
    @State private var searchModel = InstrumentSearchModel()
    @FocusState private var tickerFocused: Bool
    @State private var showInstitutionPicker = false
    @State private var errorMessage: String?
    @State private var showArchiveConfirm = false
    @State private var opened: HoldingState?
    @State private var openedInstitution: String

    init(
        category: AssetCategory, account: AssetAccount?, initialInvestmentAccount: String = "",
        customCategoryID: UUID? = nil, initialGroupID: UUID? = nil,
        initialInvestmentAccountID: UUID? = nil, cardSelection: CardSelection? = nil,
        newCreditCard: Bool = false, walletSection: WalletSection? = nil
    ) {
        self.category = category
        self.account = account
        self.newCreditCard = newCreditCard
        if let account, WalletSection.virtual.contains(account) {
            self.walletSection = .virtual
        } else if let account, CardAccountRules.supportsArtwork(account), category == .liquid {
            self.walletSection = .debit
        } else {
            self.walletSection = walletSection
        }

        self.customCategoryID = account?.customCategoryID ?? customCategoryID
        _cardSelection = State(initialValue: cardSelection)
        let storedInstitution = account?.institution ?? cardSelection?.issuer ?? ""
        _opened = State(initialValue: account.map(HoldingState.init))
        _openedInstitution = State(initialValue: storedInstitution)
        _openedAlias = State(initialValue: account?.investmentAlias)
        _investmentAlias = State(initialValue: account?.investmentAlias ?? "")
        _name = State(initialValue: account?.name ?? cardSelection?.name ?? "")
        _institution = State(initialValue: storedInstitution)
        _ticker = State(initialValue: account?.ticker ?? "")
        _subType = State(
            initialValue: account?.subType ?? (category == .investment ? .stock : .other)
        )
        _balanceText = State(initialValue: MoneyFormat.editableNumber(account?.balance ?? 0))
        _costText = State(initialValue: account?.hasKnownCost == true
                          ? MoneyFormat.editableNumber(account?.costBasis ?? 0) : "")
        _sharesText = State(initialValue: MoneyFormat.editableNumber(account?.shares ?? 0))
        _groupID = State(initialValue: account?.groupID ?? initialGroupID)
        _openedGroupID = State(initialValue: account?.groupID)
        _openedGroupName = State(initialValue: account?.groupName ?? "")
        _investmentAccountID = State(initialValue: account == nil ? initialInvestmentAccountID : account?.investmentAccountID)
        _investmentAccountName = State(initialValue: account?.investmentAccountName ?? initialInvestmentAccount)

        let defaultSymbol: String
        if let account {
            defaultSymbol = account.symbolName
        } else if category == .investment {
            defaultSymbol = "chart.line.uptrend.xyaxis"
        } else {
            defaultSymbol = category.symbolName
        }
        let preset = cardSelection.flatMap { InstitutionCatalog.preset(named: $0.issuer) }
        _selectedSymbol = State(initialValue: preset?.symbolName ?? defaultSymbol)
        _selectedBrandHex = State(initialValue: account?.brandHex ?? preset?.brandHex ?? category.defaultBrandHex)
        let customInstitution = category == .liquid
            && !storedInstitution.isEmpty
            && InstitutionCatalog.preset(named: storedInstitution) == nil
        _isCustomInstitution = State(initialValue: customInstitution)
    }

    var body: some View {
        if category == .fixed || category == .receivable || category == .liability {
            BusinessEditorView(
                category: category,
                item: account, customCategoryID: customCategoryID,
                groupID: groupID, card: cardSelection, newCreditCard: newCreditCard
            )
        } else {
            fundingEditor
        }
    }

    private var fundingEditor: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if category == .liquid { artwork }
                    identityCard
                    balanceCard
                    if category == .investment {
                        investmentCard
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .appFont(.footnote)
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
            .navigationTitle(navigationTitle)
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
                    .disabled(walletSection == .virtual && WalletTemplateKind(institution: institution) == nil)
                    .appFont(.primaryButton)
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
            .confirmationDialog(
                "目标投资账户已有同一标的", isPresented: $confirmDuplicate, titleVisibility: .visible
            ) {
                Button("保留为两笔持仓") { save(allowSeparateHolding: true) }
                Button("取消", role: .cancel) {}
            } message: {
                Text(amountsHidden ? "金额已隐藏，请确认是否保留为两笔持仓。" : duplicateWarning)
            }
            .sheet(isPresented: $editCard) {
                if let account { CardArtworkEditor(account: account) }
            }
            .sheet(isPresented: $showInstitutionPicker) {
                InstitutionPickerView(currentName: institution, excludeWallets: walletSection == .debit) { selection in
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

    private var navigationTitle: String {
        if walletSection == .virtual { return account == nil ? "添加电子钱包" : "编辑电子钱包" }
        if walletSection == .debit && account == nil { return "新增借记卡" }
        if category == .liquid { return account == nil ? "新增资金" : "编辑资金" }
        return account == nil ? "新增投资" : "编辑投资"
    }

    @ViewBuilder private var artwork: some View {
        if walletSection == .virtual {
            walletTemplates
        } else if let account {
            if CardAccountRules.supportsArtwork(account) {
                Button { editCard = true } label: {
                    VStack(spacing: 12) {
                        CardArtworkPreview(artworkID: account.artworkID, institution: account.institution)
                        Label(account.artworkID == nil ? "识别卡面" : "查看或更换卡面", systemImage: "camera")
                            .appFont(.sectionTitle)
                    }
                }
                .buttonStyle(.plain)
            } else if account.isSettlementCash {
                CardArtworkPreview(artworkID: nil, institution: institution)
            }
        } else {
            CardFacePicker(kind: .debit, artworkID: cardSelection?.artworkID, choose: { result in
                if let preset = InstitutionCatalog.preset(named: result.issuer) {
                    applyInstitution(.preset(preset))
                } else {
                    applyInstitution(.custom(result.issuer))
                }
                name = result.accountName(keeping: name, previousSuggestion: cardSelection?.name)
                cardSelection = result
            }, remove: { cardSelection = nil })
        }
    }

    private var walletTemplates: some View {
        let selected = WalletTemplateKind(institution: institution)
        return VStack(alignment: .leading, spacing: 12) {
            Text("选择钱包模板").appFont(.sectionTitle)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 12)], spacing: 12) {
                ForEach(WalletTemplateKind.allCases, id: \.self) { kind in
                    Button {
                        guard let preset = InstitutionCatalog.preset(named: kind.institution) else { return }
                        if name.isEmpty || name == selected?.title { name = kind.title }
                        applyInstitution(.preset(preset))
                    } label: {
                        VStack(spacing: 6) {
                            VirtualWalletCard(kind: kind).accessibilityHidden(true)
                            Label(kind.title, systemImage: selected == kind ? "checkmark.circle.fill" : "circle")
                                .appFont(.sectionTitle)
                                .foregroundStyle(selected == kind ? accent : Color.appSecondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == kind ? .isSelected : [])
                }
            }
        }
        .padding(14)
        .appCardStyle(radius: 16)
    }

    private var identityCard: some View {
        VStack(spacing: 12) {
            if category == .investment {
                labeledField(
                    "标的名称",
                    text: $name,
                    placeholder: "搜索标的后自动填入"
                )
                tickerSearchField
                labeledField("自定义简称（选填）", text: $investmentAlias, placeholder: "仅用于持仓列表，留空显示原名")
                investmentAccountField
                subtypePicker
            } else {
                labeledField(
                    "账户名称",
                    text: $name,
                    placeholder: walletSection == .virtual ? "例如 微信零钱" : "例如 招商银行储蓄卡"
                )

                if walletSection != .virtual {
                    institutionSelector
                        .disabled(account?.artworkID != nil || cardSelection != nil || account?.isSettlementCash == false)
                    if isCustomInstitution && account?.artworkID == nil && cardSelection == nil && account?.isSettlementCash != false {
                        labeledField("机构名称", text: $institution, placeholder: "输入机构名称")
                    }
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
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
                Spacer()
                if searchModel.isSearching {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            TextField("输入代码或名称，例如 600519 / 茅台", text: $ticker)
                .appFont(.body)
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
                        .appSymbol(.disclosure)
                        .foregroundStyle(Color.appPositive)
                    Text("\(quote.name) · 现价").appFont(.footnote).lineLimit(1)
                    Text(money.unitPrice(quote.price, isFund: subType == .fund))
                        .privateAmount(width: 60)
                        .appFont(.footnote)
                        .foregroundStyle(Color.appSecondaryText)
                        .lineLimit(1)
                }
            } else if tickerFocused,
                      searchModel.didSearch,
                      !searchModel.isSearching,
                      searchModel.suggestions.isEmpty {
                Text("未找到匹配标的，请检查代码或名称")
                    .appFont(.footnote)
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
        .onChange(of: ticker) { previous, current in
            let code = current.trimmingCharacters(in: .whitespacesAndNewlines)
            guard code != previous.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            investmentAlias = code == opened?.ticker ? (openedAlias ?? "") : ""
        }
        .onChange(of: searchModel.quote) { _, quote in
            guard let quote else { return }
            let normalizedTicker = ticker.trimmingCharacters(in: .whitespacesAndNewlines)
            // 同代码可能同时有股票和场外基金，行情只用于补空，不能覆盖已选标的或原名。
            guard quote.ticker == normalizedTicker, quote.name != quote.ticker,
                  name.isEmpty || name == normalizedTicker else { return }
            name = quote.name
        }
    }

    private func suggestionRow(_ suggestion: InstrumentSuggestion) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.name)
                    .appFont(.listTitle)
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(suggestion.code)
                    if !suggestion.marketLabel.isEmpty {
                        Text("· \(suggestion.marketLabel)")
                    }
                }
                .appNumber(.secondary)
                .foregroundStyle(Color.appSecondaryText)
            }

            Spacer(minLength: 6)

            Text(suggestion.holdingType.title)
                .appFont(.footnote)
                .foregroundStyle(accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(accent.opacity(0.14), in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func applySuggestion(_ suggestion: InstrumentSuggestion) {
        ticker = suggestion.code
        name = suggestion.name
        subType = suggestion.holdingType
        tickerFocused = false
    }

    // MARK: Investment account

    private var investmentAccountField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("投资账户")
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)

            Menu {
                Button("默认账户") { chooseBroker(nil) }
                ForEach(investmentAccounts) { item in
                    Button(item.name) { chooseBroker(item) }
                }
            } label: {
                HStack {
                    Text(investmentAccountName.isEmpty ? "默认账户" : investmentAccountName)
                        .appFont(.subheadline)
                        .foregroundStyle(Color.appPrimaryText)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .appSymbol(.disclosure)
                        .foregroundStyle(Color.appTertiaryText)
                }
            }
        }
    }

    private func chooseBroker(_ item: InvestmentAccount?) {
        if investmentAccountID != item?.id || investmentAccountName != (item?.name ?? "") {
            let returning = opened?.brokerID == item?.id && opened?.broker == (item?.name ?? "")
            groupID = returning ? openedGroupID : nil
            groupChosen = false
            needsGroupSelection = opened != nil && !returning
        }
        investmentAccountID = item?.id
        investmentAccountName = item?.name ?? ""
    }

    // MARK: Liquid: institution selector

    private var institutionSelector: some View {
        let iconColor = account == nil && institution.isEmpty ? accent : Color(hexString: selectedBrandHex)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("机构")
                if cardSelection != nil {
                    Spacer()
                    Text("已根据卡面填写")
                }
            }
            .appFont(.footnote)
            .foregroundStyle(Color.appSecondaryText)

            Button {
                showInstitutionPicker = true
            } label: {
                HStack(spacing: 10) {
                    InstitutionIcon(
                        name: institution, symbolName: selectedSymbol,
                        color: iconColor, size: 28
                    )

                    Text(institution.isEmpty ? "选择机构" : institution)
                        .appFont(.subheadline)
                        .foregroundStyle(Color.appPrimaryText)

                    Spacer()

                    Image(systemName: "chevron.down")
                        .appSymbol(.disclosure)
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
            if needsGroupSelection {
                Text("请为目标账户选择分组或「未分组」。")
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
            } else if !groupChosen && openedGroupID == nil && !openedGroupName.isEmpty {
                Text("原分组「\(openedGroupName)」待确认")
                    .appFont(.footnote)
                    .foregroundStyle(Color.appSecondaryText)
            }
            ScopedGroupPicker(
                scope: GroupScope(category: category, investmentAccountID: investmentAccountID),
                selection: Binding(get: { groupID }, set: {
                    groupID = $0
                    groupChosen = true
                    needsGroupSelection = false
                })
            )
        }
    }

    private var balanceCard: some View {
        decimalField(balanceTitle, text: $balanceText)
            .padding(14)
            .appCardStyle(radius: 16)
    }

    private var investmentCard: some View {
        VStack(spacing: 12) {
            decimalField("持仓总成本（未知可留空）", text: $costText)
            decimalField("持仓份额", text: $sharesText, isShares: true)
            Text("填写份额后，下拉刷新会用实时价格更新市值")
                .appFont(.footnote)
                .foregroundStyle(Color.appTertiaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .appCardStyle(radius: 16)
    }

    private var subtypePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("投资类别")
                .appFont(.footnote)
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
                .appFont(.sectionTitle)
                .foregroundStyle(Color.appNegative)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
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
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            TextField(placeholder, text: text)
                .appFont(.body)
                .foregroundStyle(Color.appPrimaryText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func decimalField(
        _ title: String,
        text: Binding<String>,
        isShares: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            HStack(spacing: 4) {
                Text(isShares ? "份" : money.inputPrefix)
                    .appFont(.sectionTitle)
                    .foregroundStyle(Color.appSecondaryText)
                TextField("0", text: text)
                    .accessibilityLabel(isShares ? title : "\(title)，人民币")
                    .keyboardType(.decimalPad)
                    .privateAmountField(text.wrappedValue)
                    .appNumber(.row)
                    .foregroundStyle(Color.appPrimaryText)
            }
            if !isShares {
                ConvertedAmountHint(cny: parsedNumber(text.wrappedValue))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Labels

    private var balanceTitle: String {
        switch category {
        case .investment: "当前市值"
        case .liability: "待偿还金额"
        case .fixed: "当前估值"
        case .receivable: "待收金额"
        default: "当前余额"
        }
    }

    // MARK: Actions

    private func save(allowSeparateHolding: Bool = false) {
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
        guard let balance = parsedNumber(balanceText), balance.isFinite, balance >= 0 else {
            errorMessage = "余额格式不正确"
            return
        }
        guard let cost = parsedNumber(costText), cost.isFinite, cost >= 0 else {
            errorMessage = "成本格式不正确"
            return
        }
        guard let shares = parsedNumber(sharesText), shares.isFinite, shares >= 0 else {
            errorMessage = "份额格式不正确"
            return
        }

        let trimmedInstitution = institution.trimmingCharacters(in: .whitespacesAndNewlines)
        if walletSection == .virtual && WalletTemplateKind(institution: trimmedInstitution) == nil {
            errorMessage = "请选择钱包模板"
            return
        }
        if walletSection == .debit, account?.isSettlementCash != false,
           WalletTemplateKind(institution: trimmedInstitution) != nil {
            errorMessage = "请在「电子钱包」中添加这类账户"
            return
        }
        let alias = investmentAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        let feeder = HoldingsMarket.isETFFeeder(resolvedName)
        let resolvedSubType: InvestmentSubType = category == .investment ? (feeder ? .fund : subType) : .other
        let resolvedSymbol: String
        let resolvedBrandHex = selectedBrandHex.isEmpty ? category.defaultBrandHex : selectedBrandHex
        if category == .investment {
            resolvedSymbol = resolvedSubType == .fund ? "chart.pie.fill" : "chart.line.uptrend.xyaxis"
        } else {
            resolvedSymbol = selectedSymbol.isEmpty ? category.symbolName : selectedSymbol
        }
        let resolvedInvestmentAccount = category == .investment ? investmentAccountName : (account?.investmentAccountName ?? "")
        let owners = investmentAccounts.filter { owner in
            if let investmentAccountID { return owner.id == investmentAccountID }
            return !resolvedInvestmentAccount.isEmpty && owner.name == resolvedInvestmentAccount
        }
        if category == .investment {
            guard !needsGroupSelection else {
                errorMessage = "请为目标账户选择分组或「未分组」。"
                return
            }
            guard (resolvedInvestmentAccount.isEmpty && investmentAccountID == nil) ||
                (owners.count == 1 && owners.first?.name == resolvedInvestmentAccount) else {
                errorMessage = "所属投资账户已变化或重名，请重新选择。"
                return
            }
            let changing = account == nil || opened?.ticker != trimmedTicker || opened?.brokerID != owners.first?.id
            if changing, !allowSeparateHolding,
               let duplicate = allAccounts.first(where: {
                   !$0.isArchived && $0.category == .investment && $0.id != account?.id &&
                   $0.ticker == trimmedTicker && $0.investmentAccountID == owners.first?.id &&
                   ($0.investmentAccountID != nil || $0.investmentAccountName.isEmpty)
               }) {
                let oldCost = duplicate.hasKnownCost ? money.formatted(duplicate.costBasis) : "未知"
                let newCost = costText.isEmpty ? "未知" : money.formatted(cost)
                duplicateWarning = "原持仓 \(MoneyFormat.editableNumber(duplicate.shares)) 份，成本 \(oldCost)。" +
                    "本次 \(MoneyFormat.editableNumber(shares)) 份，成本 \(newCost)。"
                confirmDuplicate = true
                return
            }
        }
        let status = costText.trimmingCharacters(in: .whitespaces).isEmpty ? "unknown" : "known"

        do {
            if let opened {
                // 识别导入可能在另一上下文中刚刚成功，不能用打开表单时的余额覆盖它。
                let edit = ModelContext(context.container)
                edit.autosaveEnabled = false
                guard let account = try edit.fetch(FetchDescriptor<AssetAccount>()).first(where: { $0.id == opened.id }),
                      !account.isArchived, account.name == opened.name, account.institution == openedInstitution,
                      account.investmentAlias == openedAlias,
                      account.groupID == openedGroupID, account.groupName == openedGroupName,
                      account.artworkID == nil || trimmedInstitution == openedInstitution,
                      account.ticker == opened.ticker, account.shares == opened.quantity, account.costBasis == opened.cost,
                      account.investmentAccountID == opened.brokerID, account.investmentAccountName == opened.broker,
                      account.costStatusRaw == opened.status, account.holdingCheckedAt == opened.checkedAt else {
                    errorMessage = "账户已变化，请重新打开后编辑。"
                    return
                }
                let editsAmount = balanceText != MoneyFormat.editableNumber(opened.balance)
                guard !editsAmount || account.balance == opened.balance else {
                    errorMessage = "余额已更新，请重新打开后核对。"
                    return
                }
                account.symbolName = resolvedSymbol
                account.brandHex = resolvedBrandHex
                if category == .investment {
                    if account.ticker != trimmedTicker || account.subType != resolvedSubType ||
                        account.shares != shares || editsAmount || account.investmentAccountID != owners.first?.id {
                        account.holdingCheckedAt = nil
                        account.quoteFetchedAt = nil
                    }
                    account.investmentAccountID = owners.first?.id
                    account.investmentAccountName = resolvedInvestmentAccount
                    account.investmentAlias = alias.isEmpty ? nil : alias
                    account.isExchangeTradedFund = !feeder && HoldingsMarket.isETF(trimmedTicker) &&
                        (resolvedSubType == .stock || resolvedName.localizedCaseInsensitiveContains("ETF") ||
                         (account.ticker == trimmedTicker && account.usesExchangeQuotes))
                    if account.costBasis != cost || account.hasKnownCost != (status == "known") {
                        account.costStatusRaw = status
                    }
                }
                if groupChosen || openedGroupID != nil || openedGroupName.isEmpty {
                    try AssetOrganization.assignGroup(groupID, to: account, in: edit)
                }
                try LedgerEngine.updateAccount(
                    account: account,
                    name: resolvedName,
                    institution: trimmedInstitution,
                    ticker: trimmedTicker,
                    subType: resolvedSubType,
                    costBasis: cost,
                    shares: shares,
                    newBalance: editsAmount ? balance : account.balance,
                    note: "编辑账户",
                    context: edit,
                    groupName: account.groupName,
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
                    investmentAccountName: resolvedInvestmentAccount
                )
                if category == .investment {
                    created.investmentAccountID = owners.first?.id
                    created.costStatusRaw = status
                    created.investmentAlias = alias.isEmpty ? nil : alias
                    created.isExchangeTradedFund = !feeder && HoldingsMarket.isETF(trimmedTicker) &&
                        (resolvedSubType == .stock || resolvedName.localizedCaseInsensitiveContains("ETF"))
                }
                if let cardSelection, category == .liquid, cardSelection.category == .liquid {
                    guard cardSelection.issuer == trimmedInstitution else {
                        errorMessage = "卡面和发卡行不匹配，请重新核对。"
                        return
                    }
                    created.artworkID = cardSelection.artworkID
                    created.productID = cardSelection.productID
                    created.cardSource = "catalog"
                }
                try AssetOrganization.assignGroup(groupID, to: created, in: context)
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
            .replacingOccurrences(of: AppCurrency.cny.symbol, with: "")
            .trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty { return 0 }
        return Double(cleaned)
    }
}

#Preview {
    AccountEditorView(category: .liquid, account: nil)
        .modelContainer(PreviewSeeder.previewContainer())
}
