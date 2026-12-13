import SwiftUI
import SwiftData
import Foundation

/// 「添加投资标的」：所属账户 + 搜索 + 结果（现价/类型）+ 一键添加。
struct AddInvestmentView: View {
    let initialAccountName: String
    let onAdded: ((AssetAccount) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent

    @Query(sort: \AssetAccount.sortOrder) private var allAccounts: [AssetAccount]
    @Query(sort: \InvestmentAccount.sortOrder) private var investmentAccounts: [InvestmentAccount]

    @State private var query = ""
    @State private var accountName: String
    @State private var searchModel = InstrumentSearchModel()
    @State private var errorMessage: String?
    @State private var isAdding = false
    @FocusState private var searchFocused: Bool

    init(initialAccountName: String, onAdded: ((AssetAccount) -> Void)? = nil) {
        self.initialAccountName = initialAccountName
        self.onAdded = onAdded
        _accountName = State(initialValue: initialAccountName)
    }

    var body: some View {
        VStack(spacing: 14) {
            header
            accountRow
            searchField

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12))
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
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.appPrimaryText)

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .font(.system(size: 16))
                .foregroundStyle(accent)
            }
        }
        .padding(.top, 6)
    }

    private var accountRow: some View {
        HStack(spacing: 8) {
            Text("所属账户：")
                .font(.system(size: 14))
                .foregroundStyle(Color.appSecondaryText)

            Menu {
                Button("默认账户") { accountName = "" }
                ForEach(investmentAccounts) { account in
                    Button(account.name) { accountName = account.name }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(accountName.isEmpty ? "默认账户" : accountName)
                        .font(.system(size: 14, weight: .medium))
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
                .font(.system(size: 16))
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
                    .font(.system(size: 13))
                    .foregroundStyle(Color.appSecondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if searchModel.isSearching, searchModel.suggestions.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if searchModel.suggestions.isEmpty, searchModel.didSearch {
            Text("未找到匹配标的")
                .font(.system(size: 14))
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
                        .font(.appNumber(13, weight: .regular))
                        .foregroundStyle(Color.appSecondaryText)
                    Text(suggestion.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                        .lineLimit(1)
                }

                Text(suggestion.kind == .fund ? "基金" : "股票")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.appSecondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.appElevated, in: Capsule())
            }

            Spacer(minLength: 8)

            Text(priceText(for: suggestion))
                .font(.appNumber(14, weight: .medium))
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(1)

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
        guard let price = searchModel.prices[suggestion.code], price > 0 else {
            return "—"
        }
        if suggestion.kind == .fund {
            return String(format: "%.4f", price)
        }
        return MoneyFormat.currency(price, decimals: true)
    }

    // MARK: Add

    private func add(_ suggestion: InstrumentSuggestion) {
        errorMessage = nil

        let duplicate = allAccounts.contains {
            !$0.isArchived
                && $0.category == .investment
                && $0.ticker == suggestion.code
                && $0.investmentAccountName == accountName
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
            subType: suggestion.kind == .fund ? .fund : .stock,
            ticker: suggestion.code,
            symbolName: suggestion.kind == .fund ? "chart.pie.fill" : "chart.line.uptrend.xyaxis",
            brandHex: "#6C5CE7",
            balance: 0,
            costBasis: 0,
            shares: 0,
            sortOrder: nextOrder,
            investmentAccountName: accountName
        )

        do {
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
        .environment(\.appAccent, AccentTheme.purple.color)
        .modelContainer(PreviewSeeder.previewContainer())
}
