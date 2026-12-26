import SwiftUI
import SwiftData

/// 固定资产 / 应收款 / 负债的通用明细页。
struct GenericCategoryView: View {
    let category: AssetCategory

    @Environment(\.appAccent) private var accent
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @State private var editorTarget: AccountEditorTarget?

    private var items: [AssetAccount] {
        accounts.filter { !$0.isArchived && $0.category == category }
    }

    private var total: Double {
        items.reduce(0) { $0 + $1.balance }
    }

    private var caption: String {
        switch category {
        case .liability: "待偿还总额"
        case .fixed: "固定资产总额"
        case .receivable: "应收账款总额"
        default: "资产总额"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    AmountText(value: total, size: 40, hidden: amountsHidden)
                    Text(caption)
                        .appFont(13)
                        .foregroundStyle(Color.appSecondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)

                SectionCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(items) { account in
                            Button {
                                editorTarget = AccountEditorTarget(
                                    category: category,
                                    account: account
                                )
                            } label: {
                                row(account)
                            }
                            .buttonStyle(.plain)
                            if account.id != items.last?.id {
                                SettingsDivider()
                            }
                        }
                        if items.isEmpty {
                            Text("暂无\(category.title)账户，点右上角 + 新建")
                                .appFont(14)
                                .foregroundStyle(Color.appSecondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 36)
                        }
                    }
                }

                Text("Phase 2 起支持点击账户编辑或归档")
                    .appFont(12)
                    .foregroundStyle(Color.appTertiaryText)
                    .padding(.top, 4)
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .appScreenBackground()
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editorTarget = AccountEditorTarget(category: category, account: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .accessibilityLabel("新增账户")
            }
        }
        .sheet(item: $editorTarget) { target in
            AccountEditorView(category: target.category, account: target.account)
                .presentationDetents([.large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
    }

    private func row(_ account: AssetAccount) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.14))
                Image(systemName: account.symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 34, height: 34)

            ValueRow(
                label: VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                        .appFont(15, weight: .medium)
                        .foregroundStyle(Color.appPrimaryText)
                    Text(account.institution.isEmpty ? category.subtitle : account.institution)
                        .appFont(11)
                        .foregroundStyle(Color.appSecondaryText)
                },
                value: AmountText(value: account.balance, size: 16, weight: .semibold, hidden: amountsHidden)
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

#Preview {
    NavigationStack {
        GenericCategoryView(category: .liability)
    }
    .navigationBarBackButtonHidden(false)
    .modelContainer(PreviewSeeder.previewContainer())
}
