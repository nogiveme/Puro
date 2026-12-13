import SwiftUI
import SwiftData

/// 投资账户管理：新建、重命名、删除。持仓通过名称关联，空名称属于默认账户。
struct InvestmentAccountsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \InvestmentAccount.sortOrder) private var accounts: [InvestmentAccount]
    @Query(sort: \AssetAccount.sortOrder) private var holdings: [AssetAccount]

    @State private var alertMode: AlertMode?
    @State private var draftName = ""
    @State private var isShowingAlert = false
    @State private var deleteTarget: InvestmentAccount?
    @State private var isShowingDelete = false

    enum AlertMode: Identifiable {
        case create
        case rename(InvestmentAccount)

        var id: String {
            switch self {
            case .create: "create"
            case .rename(let account): account.id.uuidString
            }
        }

        var title: String {
            switch self {
            case .create: "新建投资账户"
            case .rename: "重命名投资账户"
            }
        }

        var confirmTitle: String {
            switch self {
            case .create: "创建"
            case .rename: "保存"
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    SectionCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(accounts) { account in
                                row(account)
                                if account.id != accounts.last?.id {
                                    SettingsDivider()
                                }
                            }
                            if accounts.isEmpty {
                                Text("还没有投资账户，点右上角 + 新建；不建也行，持仓默认归入默认账户")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.appSecondaryText)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 32)
                            }
                        }
                    }

                    Text("默认账户显示全部持仓；删除账户后，其持仓会回到默认账户。")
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
            .navigationTitle("投资账户")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.appBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(Color.appSecondaryText)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        draftName = ""
                        alertMode = .create
                        isShowingAlert = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AccentTheme.purple.color)
                    }
                    .accessibilityLabel("新建投资账户")
                }
            }
            .alert(alertMode?.title ?? "", isPresented: $isShowingAlert) {
                TextField("账户名称，例如 华泰证券", text: $draftName)
                Button("取消", role: .cancel) { isShowingAlert = false }
                Button(alertMode?.confirmTitle ?? "保存") { commitAlert() }
            }
            .confirmationDialog(
                "删除后，账户下的持仓会回到默认账户。",
                isPresented: $isShowingDelete,
                titleVisibility: .visible
            ) {
                Button("删除账户", role: .destructive) { deleteAccount() }
                Button("取消", role: .cancel) {
                    deleteTarget = nil
                    isShowingDelete = false
                }
            }
        }
    }

    private func row(_ account: InvestmentAccount) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(AccentTheme.purple.color.opacity(0.14))
                Image(systemName: "building.columns.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AccentTheme.purple.color)
            }
            .frame(width: 32, height: 32)

            Text(account.name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.appPrimaryText)

            Spacer(minLength: 8)

            Text("\(holdingCount(for: account)) 个持仓")
                .font(.system(size: 12))
                .foregroundStyle(Color.appSecondaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                draftName = account.name
                alertMode = .rename(account)
                isShowingAlert = true
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deleteTarget = account
                isShowingDelete = true
            } label: {
                Label("删除账户", systemImage: "trash")
            }
        }
    }

    private func holdingCount(for account: InvestmentAccount) -> Int {
        holdings.filter {
            !$0.isArchived
                && $0.category == .investment
                && $0.investmentAccountName == account.name
        }.count
    }

    private func commitAlert() {
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let mode = alertMode else { return }

        switch mode {
        case .create:
            let nextOrder = (accounts.map(\.sortOrder).max() ?? 0) + 1
            context.insert(InvestmentAccount(name: name, sortOrder: nextOrder))
        case .rename(let account):
            let oldName = account.name
            account.name = name
            for holding in holdings where holding.investmentAccountName == oldName {
                holding.investmentAccountName = name
            }
        }
        try? context.save()
        alertMode = nil
        isShowingAlert = false
    }

    private func deleteAccount() {
        guard let account = deleteTarget else { return }
        for holding in holdings where holding.investmentAccountName == account.name {
            holding.investmentAccountName = ""
        }
        context.delete(account)
        try? context.save()
        deleteTarget = nil
        isShowingDelete = false
    }
}

#Preview {
    InvestmentAccountsView()
        .modelContainer(PreviewSeeder.previewContainer())
}
