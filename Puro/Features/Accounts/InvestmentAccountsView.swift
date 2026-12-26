import SwiftUI
import SwiftData

/// 投资账户管理：新建、重命名、删除。以 ID 保持分组和持仓关联。
struct InvestmentAccountsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Query(sort: \InvestmentAccount.sortOrder) private var accounts: [InvestmentAccount]
    @Query(sort: \AssetAccount.sortOrder) private var holdings: [AssetAccount]

    @State private var alertMode: AlertMode?
    @State private var draftName = ""
    @State private var isShowingAlert = false
    @State private var deleteTarget: InvestmentAccount?
    @State private var isShowingDelete = false
    @State private var issue: String?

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
                    if let issue {
                        Text(issue).appFont(13).foregroundStyle(Color.appNegative)
                    }
                    SectionCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(accounts) { account in
                                row(account)
                                if account.id != accounts.last?.id {
                                    SettingsDivider()
                                }
                            }
                            if accounts.isEmpty {
                                Text("点右上角加号新建投资账户，也可直接使用默认账户。")
                                    .appFont(13)
                                    .foregroundStyle(Color.appSecondaryText)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 32)
                            }
                        }
                    }

                    Text("「全部账户」仅供汇总。长按可修改名称，移除持仓、券商现金及分组后才能删除账户。")
                        .appFont(11)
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
                            .foregroundStyle(accent)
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
                "确认删除此空账户？",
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
                    .fill(accent.opacity(0.14))
                Image(systemName: "building.columns.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 32, height: 32)

            Text(account.name)
                .appFont(15, weight: .medium)
                .foregroundStyle(Color.appPrimaryText)

            Spacer(minLength: 8)

            Text("\(holdingCount(for: account)) 个持仓")
                .appFont(12)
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
        holdings.filter { holding in
            guard !holding.isArchived, holding.category == .investment else { return false }
            if let owner = holding.investmentAccountID { return owner == account.id }
            return holding.investmentAccountName == account.name
        }.count
    }

    private func commitAlert() {
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let mode = alertMode else { return }
        issue = nil
        if case .rename(let account) = mode, name == account.name { return }
        guard !["默认账户", "全部账户"].contains(name), !accounts.contains(where: { $0.name == name }) else {
            issue = "该投资账户名称已使用，请换一个名称。"
            return
        }

        switch mode {
        case .create:
            let nextOrder = (accounts.map(\.sortOrder).max() ?? 0) + 1
            context.insert(InvestmentAccount(name: name, sortOrder: nextOrder))
        case .rename(let account):
            let oldName = account.name
            let unique = accounts.filter { $0.name == oldName }.count == 1
            account.name = name
            for holding in holdings where (holding.category == .investment || holding.investmentAccountID != nil) &&
                (holding.investmentAccountID == account.id ||
                 (unique && holding.investmentAccountID == nil && holding.investmentAccountName == oldName)) {
                holding.investmentAccountName = name
                holding.investmentAccountID = account.id
            }
        }
        do { try context.save() }
        catch { context.rollback(); issue = error.localizedDescription }
        alertMode = nil
        isShowingAlert = false
    }

    private func deleteAccount() {
        guard let account = deleteTarget else { return }
        guard !holdings.contains(where: {
            $0.investmentAccountID == account.id ||
            ($0.category == .investment && $0.investmentAccountID == nil && $0.investmentAccountName == account.name)
        }) else {
            issue = "该账户仍有关联持仓或券商现金，无法删除。请先核对明细及归档记录。"
            return
        }
        do {
            let key = GroupScope(category: .investment, investmentAccountID: account.id).key
            guard try !context.fetch(FetchDescriptor<AssetGroup>()).contains(where: { $0.scopeKey == key }) else {
                issue = "该账户仍有分组，请先删除空分组。"
                return
            }
            context.delete(account)
            try context.save()
        } catch {
            context.rollback()
            issue = error.localizedDescription
        }
        deleteTarget = nil
        isShowingDelete = false
    }
}

#Preview {
    InvestmentAccountsView()
        .modelContainer(PreviewSeeder.previewContainer())
}
