import SwiftUI
import SwiftData
import Foundation

/// 「添加投资标的」：所属账户 + 搜索 + 结果（现价/类型）+ 一键添加。
struct AddInvestmentView: View {
    let initialAccountName: String
    let onAdded: ((AssetAccount) -> Void)?

    @Environment(\.displayCurrency) private var money
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent

    @Query(sort: \AssetAccount.sortOrder) private var allAccounts: [AssetAccount]
    @Query(sort: \InvestmentAccount.sortOrder) private var investmentAccounts: [InvestmentAccount]

    @State private var query = ""
    @State private var accountName: String
    @State private var accountID: UUID?
    @State private var groupID: UUID?
    @State private var searchModel = InstrumentSearchModel()
    @State private var errorMessage: String?
    @State private var isAdding = false
    @FocusState private var searchFocused: Bool

    init(initialAccountName: String, initialAccountID: UUID? = nil, initialGroupID: UUID? = nil,
         onAdded: ((AssetAccount) -> Void)? = nil) {
        self.initialAccountName = initialAccountName
        self.onAdded = onAdded
        _accountName = State(initialValue: initialAccountName)
        _accountID = State(initialValue: initialAccountID)
        _groupID = State(initialValue: initialGroupID)
    }

    var body: some View {
        VStack(spacing: 14) {
            header
            accountRow
            ScopedGroupPicker(scope: GroupScope(category: .investment, investmentAccountID: accountID),
                              selection: $groupID)
            searchField

            if let errorMessage {
                Text(errorMessage)
                    .appFont(12)
                    .foregroundStyle(Color.appNegative)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            resultsView
        }
        .padding(.horizontal, Theme.Spacing.screen)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .appScreenBackground()
        .onAppear {
            if accountID == nil, !accountName.isEmpty {
                let matches = investmentAccounts.filter { $0.name == accountName }
                if matches.count == 1 { accountID = matches[0].id }
            }
            searchFocused = true
        }
        .task(id: query) { [model = searchModel, query] in
            await model.search(query)
        }
    }

    // MARK: Header

    private var header: some View {
        ZStack {
            Text("添加投资标的")
                .appFont(17, weight: .semibold)
                .foregroundStyle(Color.appPrimaryText)

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .appFont(16)
                .foregroundStyle(accent)
            }
        }
        .padding(.top, 6)
    }

    private var accountRow: some View {
        HStack(spacing: 8) {
            Text("所属账户：")
                .appFont(14)
                .foregroundStyle(Color.appSecondaryText)

            Menu {
                Button("默认账户") {
                    if accountID != nil { groupID = nil }
                    accountName = ""
                    accountID = nil
                }
                ForEach(investmentAccounts) { account in
                    Button(account.name) {
                        if accountID != account.id { groupID = nil }
                        accountName = account.name
                        accountID = account.id
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(accountName.isEmpty ? "默认账户" : accountName)
                        .appFont(14, weight: .medium)
                        .foregroundStyle(Color.appPrimaryText)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.appTertiaryText)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.appElevated, in: Capsule())
            }

            Spacer(minLength: 0)

            if isAdding {
                ProgressView()
                    .controlSize(.mini)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Color.appSecondaryText)

            TextField("搜索代码或名称", text: $query)
                .appFont(16)
                .foregroundStyle(Color.appPrimaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.appTertiaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(
            Color.appElevated,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accent.opacity(searchFocused ? 0.7 : 0), lineWidth: 1.5)
        )
    }

    // MARK: Results

    @ViewBuilder
    private var resultsView: some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedQuery.count < 2 {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.appTertiaryText)
                Text("输入代码或名称开始搜索")
                    .appFont(13)
                    .foregroundStyle(Color.appSecondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if searchModel.isSearching, searchModel.suggestions.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if searchModel.suggestions.isEmpty, searchModel.didSearch {
            Text("未找到匹配标的")
                .appFont(14)
                .foregroundStyle(Color.appSecondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(searchModel.suggestions.prefix(8))) { suggestion in
                        resultRow(suggestion)

                        if suggestion.id != searchModel.suggestions.prefix(8).last?.id {
                            Divider()
                                .overlay(Color.appStroke)
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(
                    Color.appCard,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .shadow(color: Color.black.opacity(0.05), radius: 16, x: 0, y: 8)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func resultRow(_ suggestion: InstrumentSuggestion) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(suggestion.code)
                        .appNumber(13, weight: .regular)
                        .foregroundStyle(Color.appSecondaryText)
                    Text(suggestion.name)
                        .appFont(15, weight: .semibold)
                        .foregroundStyle(Color.appPrimaryText)
                        .lineLimit(1)
                }

                Text(suggestion.kind == .fund ? "基金" : "股票")
                    .appFont(10, weight: .medium)
                    .foregroundStyle(Color.appSecondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.appElevated, in: Capsule())
            }

            Spacer(minLength: 8)

            Text(priceText(for: suggestion))
                .appNumber(14, weight: .medium)
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Button {
                add(suggestion)
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(isAdding)
            .accessibilityLabel("添加 \(suggestion.name)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func priceText(for suggestion: InstrumentSuggestion) -> String {
        guard let price = searchModel.prices[suggestion.id], price > 0 else {
            return "—"
        }
        return money.unitPrice(price, isFund: suggestion.kind == .fund)
    }

    // MARK: Add

    private func add(_ suggestion: InstrumentSuggestion) {
        errorMessage = nil
        let owners = investmentAccounts.filter { $0.id == accountID && $0.name == accountName }
        guard (accountName.isEmpty && accountID == nil) || owners.count == 1 else {
            errorMessage = "投资账户已变化或重名，请重新选择"
            return
        }

        let duplicate = allAccounts.contains {
            !$0.isArchived
                && $0.category == .investment
                && $0.ticker == suggestion.code
                && $0.usesExchangeQuotes == (suggestion.kind == .stock)
                && ($0.investmentAccountID == nil ? $0.investmentAccountName == accountName :
                    $0.investmentAccountID == accountID)
        }
        guard !duplicate else {
            errorMessage = "该标的已在当前账户中"
            return
        }

        isAdding = true
        let nextOrder = (allAccounts
            .filter { $0.category == .investment }
            .map(\.sortOrder)
            .max() ?? 0) + 1
        let created = AssetAccount(
            name: suggestion.name,
            category: .investment,
            subType: suggestion.kind == .fund || HoldingsMarket.isETF(suggestion.code) ? .fund : .stock,
            ticker: suggestion.code,
            symbolName: suggestion.kind == .fund ? "chart.pie.fill" : "chart.line.uptrend.xyaxis",
            brandHex: AssetCategory.investment.defaultBrandHex,
            balance: 0,
            costBasis: 0,
            shares: 0,
            sortOrder: nextOrder,
            investmentAccountName: accountName
        )

        created.investmentAccountID = owners.first?.id
        created.isExchangeTradedFund = suggestion.kind == .stock && HoldingsMarket.isETF(suggestion.code)
        do {
            try AssetOrganization.assignGroup(groupID, to: created, in: context)
            try LedgerEngine.createAccount(created, context: context)
            onAdded?(created)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            isAdding = false
        }
    }
}

#Preview {
    AddInvestmentView(initialAccountName: "华泰证券")
        .modelContainer(PreviewSeeder.previewContainer())
}
