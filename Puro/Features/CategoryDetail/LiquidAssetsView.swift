import SwiftUI
import SwiftData
import Foundation

/// 屏 3：流动资金明细。
struct LiquidAssetsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false

    @State private var isSearching = false
    @State private var searchText = ""
    @State private var editorTarget: AccountEditorTarget?

    private var liquidAccounts: [AssetAccount] {
        accounts.filter { !$0.isArchived && $0.category == .liquid }
    }

    private var filteredAccounts: [AssetAccount] {
        guard !searchText.isEmpty else { return liquidAccounts }
        return liquidAccounts.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.institution.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var total: Double {
        liquidAccounts.reduce(0) { $0 + $1.balance }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    AmountText(value: total, size: 40, hidden: amountsHidden)
                    Text("流动资产总计")
                        .appFont(13)
                        .foregroundStyle(Color.appSecondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)

                if isSearching {
                    searchField
                }

                SectionCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(filteredAccounts) { account in
                            Button {
                                editorTarget = AccountEditorTarget(category: .liquid, account: account)
                            } label: {
                                row(account)
                            }
                            .buttonStyle(.plain)
                            if account.id != filteredAccounts.last?.id {
                                SettingsDivider()
                            }
                        }
                        if filteredAccounts.isEmpty {
                            emptyState
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .appScreenBackground()
        .navigationTitle("流动资金")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton()
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    editorTarget = AccountEditorTarget(category: .liquid, account: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .accessibilityLabel("新增账户")

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isSearching.toggle()
                    }
                    if !isSearching { searchText = "" }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(accent)
                }
                .accessibilityLabel("搜索账户")
            }
        }
        .safeAreaInset(edge: .bottom) {
            footerButtons
        }
        .sheet(item: $editorTarget) { target in
            AccountEditorView(category: target.category, account: target.account)
                .presentationDetents([.large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
    }

    // MARK: Rows

    private func row(_ account: AssetAccount) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(hexString: account.brandHex).opacity(0.14))
                Image(systemName: account.symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hexString: account.brandHex))
            }
            .frame(width: 34, height: 34)

            ValueRow(
                label: VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                        .appFont(15, weight: .medium)
                        .foregroundStyle(Color.appPrimaryText)
                    if !account.institution.isEmpty {
                        Text(account.institution)
                            .appFont(11)
                            .foregroundStyle(Color.appSecondaryText)
                    }
                },
                value: AmountText(value: account.balance, size: 16, weight: .semibold, hidden: amountsHidden)
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.system(size: 22))
                .foregroundStyle(Color.appTertiaryText)
            Text("没有匹配的账户")
                .appFont(14)
                .foregroundStyle(Color.appSecondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Color.appSecondaryText)
            TextField("搜索账户", text: $searchText)
                .appFont(15)
                .foregroundStyle(Color.appPrimaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.appTertiaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Footer

    private var footerButtons: some View {
        HStack(spacing: 12) {
            Button {
                router.presentQuickAction(.updateBalance)
            } label: {
                Text("更新余额")
                    .appFont(16, weight: .semibold)
                    .foregroundStyle(onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
                    .background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                router.presentQuickAction(.transfer)
            } label: {
                Text("账户转账")
                    .appFont(16, weight: .semibold)
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
                    .background(
                        accent.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Spacing.screen)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }
}

#Preview {
    NavigationStack {
        LiquidAssetsView()
    }
    .environment(AppRouter())
    .modelContainer(PreviewSeeder.previewContainer())
}
