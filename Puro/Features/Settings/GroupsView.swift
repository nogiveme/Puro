import SwiftUI
import SwiftData

/// 自定义分组管理（Phase 4）。
struct GroupsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \AssetGroup.sortOrder) private var groups: [AssetGroup]
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]

    @State private var alertMode: GroupAlertMode?
    @State private var draftName = ""
    @State private var isShowingAlert = false
    @State private var deleteTarget: AssetGroup?
    @State private var isShowingDelete = false

    private let palette = ["#6C5CE7", "#0A84FF", "#10B981", "#F59E0B", "#EC4899"]

    enum GroupAlertMode: Identifiable {
        case create
        case rename(AssetGroup)

        var id: String {
            switch self {
            case .create: "create"
            case .rename(let group): group.id.uuidString
            }
        }

        var title: String {
            switch self {
            case .create: "新建分组"
            case .rename: "重命名分组"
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
        ScrollView {
            VStack(spacing: 14) {
                SectionCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(groups) { group in
                            row(group)
                            if group.id != groups.last?.id {
                                SettingsDivider()
                            }
                        }
                        if groups.isEmpty {
                            Text("还没有自定义分组，点右上角 + 新建")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.appSecondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 36)
                        }
                    }
                }

                Text("分组只做账户标记，不影响净资产统计。长按分组可重命名或删除。")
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
        .navigationTitle("自定义分组")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton(label: "设置")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    draftName = ""
                    alertMode = .create
                    isShowingAlert = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AccentTheme.pink.color)
                }
                .accessibilityLabel("新建分组")
            }
        }
        .alert(alertMode?.title ?? "", isPresented: $isShowingAlert) {
            TextField("分组名称", text: $draftName)
            Button("取消", role: .cancel) {
                isShowingAlert = false
            }
            Button(alertMode?.confirmTitle ?? "保存") {
                commitAlert()
            }
        }
        .confirmationDialog(
            "删除后，组内账户会变为未分组。",
            isPresented: $isShowingDelete,
            titleVisibility: .visible
        ) {
            Button("删除分组", role: .destructive) { deleteGroup() }
            Button("取消", role: .cancel) {
                deleteTarget = nil
                isShowingDelete = false
            }
        }
    }

    private func row(_ group: AssetGroup) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hexString: group.colorHex))
                .frame(width: 12, height: 12)

            Text(group.name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.appPrimaryText)

            Spacer(minLength: 8)

            Text("\(accountCount(for: group)) 个账户")
                .font(.system(size: 12))
                .foregroundStyle(Color.appSecondaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                draftName = group.name
                alertMode = .rename(group)
                isShowingAlert = true
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deleteTarget = group
                isShowingDelete = true
            } label: {
                Label("删除分组", systemImage: "trash")
            }
        }
    }

    private func accountCount(for group: AssetGroup) -> Int {
        accounts.filter { !$0.isArchived && $0.groupName == group.name }.count
    }

    private func commitAlert() {
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let mode = alertMode else { return }

        switch mode {
        case .create:
            let color = palette[groups.count % palette.count]
            let nextOrder = (groups.map(\.sortOrder).max() ?? 0) + 1
            context.insert(AssetGroup(name: name, colorHex: color, sortOrder: nextOrder))
        case .rename(let group):
            let oldName = group.name
            group.name = name
            for account in accounts where account.groupName == oldName {
                account.groupName = name
            }
        }
        try? context.save()
        alertMode = nil
        isShowingAlert = false
    }

    private func deleteGroup() {
        guard let group = deleteTarget else { return }
        for account in accounts where account.groupName == group.name {
            account.groupName = ""
        }
        context.delete(group)
        try? context.save()
        deleteTarget = nil
        isShowingDelete = false
    }
}

#Preview {
    NavigationStack {
        GroupsView()
    }
    .modelContainer(PreviewSeeder.previewContainer())
}
