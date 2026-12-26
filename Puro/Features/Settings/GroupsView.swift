import SwiftUI
import SwiftData

/// 同一范围的分组标题、可折叠小计和未分组明细。筛选和行内容交给业务页面。
struct GroupSections<Content: View>: View {
    let scope: GroupScope
    let accounts: [AssetAccount]
    var onAdd: ((UUID?) -> Void)?
    private let content: ([AssetAccount]) -> Content

    @Query(sort: \AssetGroup.sortOrder) private var groups: [AssetGroup]
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @State private var collapsed = Set<String>()

    init(scope: GroupScope, accounts: [AssetAccount], onAdd: ((UUID?) -> Void)? = nil,
         @ViewBuilder content: @escaping ([AssetAccount]) -> Content) {
        self.scope = scope
        self.accounts = accounts
        self.onAdd = onAdd
        self.content = content
    }

    var body: some View {
        let visible = scope.visibleGroups(in: groups)
        let known = Set(visible.map(\.id))
        let grouped = Dictionary(grouping: accounts, by: { $0.groupID.flatMap { known.contains($0) ? $0 : nil } })
        if visible.isEmpty {
            content(accounts)
        } else {
            VStack(spacing: 16) {
                ForEach(visible) { group in
                    let items = grouped[group.id] ?? []
                    if !items.isEmpty || onAdd != nil {
                        section(group: group, items: items)
                    }
                }
                if let items = grouped[nil], !items.isEmpty {
                    section(group: nil, items: items)
                }
            }
        }
    }

    private func section(group: AssetGroup?, items: [AssetAccount]) -> some View {
        let key = scope.key + (group?.id.uuidString ?? "/none")
        let closed = collapsed.contains(key)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if closed { collapsed.remove(key) } else { collapsed.insert(key) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: closed ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.appSecondaryText)
                    Text(group?.name ?? "未分组").appFont(14, weight: .medium)
                    Spacer()
                    AmountText(value: items.reduce(0) { $0 + $1.balance }, size: 14, weight: .medium, hidden: hidden)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(closed ? "展开分组" : "折叠分组")
            .contextMenu {
                if let onAdd {
                    Button("在此组新增") { onAdd(group?.id) }
                }
            }
            if !closed {
                if items.isEmpty, let onAdd {
                    Button { onAdd(group?.id) } label: {
                        HStack {
                            Text(scope.category == .investment ? "暂无持仓" : "暂无明细")
                            Spacer()
                            Image(systemName: "plus")
                        }
                        .foregroundStyle(Color.appSecondaryText)
                        .padding(16)
                        .background(Color.appCard, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                } else {
                    content(items)
                }
            }
        }
    }
}

/// 在新增或编辑明细时选组。新建分组后直接选中。
struct ScopedGroupPicker: View {
    let scope: GroupScope
    @Binding var selection: UUID?
    @Query(sort: \AssetGroup.sortOrder) private var groups: [AssetGroup]
    @State private var presenting = false

    var body: some View {
        Button {
            presenting = true
        } label: {
            HStack {
                Text("分组")
                Spacer()
                let selected = groups.first { $0.scopeKey == scope.key && $0.id == selection }
                SettingsDisclosure(value: selected?.name ?? (selection == nil ? "未分组" : "请重新选择"))
            }
            .foregroundStyle(Color.appPrimaryText)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $presenting) {
            GroupsView(scope: scope, selection: $selection)
        }
    }
}

struct GroupsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Query(sort: \AssetGroup.sortOrder) private var groups: [AssetGroup]
    @Query(sort: \InvestmentAccount.sortOrder) private var brokers: [InvestmentAccount]
    @Query private var customCategories: [CustomAssetCategory]

    @State private var scope: GroupScope
    @State private var editor: EditRequest?
    @State private var pendingSelection: UUID?
    @State private var error: String?
    private let selection: Binding<UUID?>?

    private struct EditRequest: Identifiable {
        let id = UUID()
        let group: AssetGroup?
    }

    init(scope: GroupScope, selection: Binding<UUID?>? = nil) {
        _scope = State(initialValue: scope)
        self.selection = selection
    }

    private var current: [AssetGroup] {
        scope.visibleGroups(in: groups)
    }

    private var scopeTitle: String {
        if let id = scope.customCategoryID {
            return customCategories.first { $0.id == id }?.name ?? "待同步分类"
        }
        if scope.category == .investment {
            guard let id = scope.investmentAccountID else { return "默认账户" }
            return brokers.first { $0.id == id }?.name ?? "待同步账户"
        }
        return scope.category.title
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text("当前范围")
                        .font(.subheadline)
                        .foregroundStyle(Color.appSecondaryText)
                    HStack {
                        Text(scopeTitle).appFont(26, weight: .bold)
                        Spacer()
                        if scope.category == .investment, selection == nil {
                            switchAccount
                        }
                    }
                    groupList
                    Text("分组只对\(scopeTitle)生效，其他\(scope.category == .investment ? "账户" : "分类")可以使用同名分组。")
                        .font(.footnote)
                        .foregroundStyle(Color.appSecondaryText)
                        .padding(.horizontal, 4)
                    Button { editor = EditRequest(group: nil) } label: {
                        SettingsCard {
                            SettingsRow(symbol: "plus", title: "新建分组") {
                                SettingsDisclosure()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    if selection == nil { unassignedGroups }
                    if let error { Text(error).font(.footnote).foregroundStyle(Color.appNegative) }
                }
                .padding(Theme.Spacing.screen)
            }
            .appScreenBackground()
            .navigationTitle(selection == nil ? "管理分组" : "选择分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { NavigationBackButton(label: "") }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editor = EditRequest(group: nil) } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(onAccent)
                            .frame(width: 36, height: 36)
                            .background(accent, in: Circle())
                    }
                    .accessibilityLabel("新建分组")
                }
            }
            .sheet(item: $editor, onDismiss: {
                if let selection, let pendingSelection {
                    selection.wrappedValue = pendingSelection
                    dismiss()
                }
            }) { request in
                GroupNameEditor(group: request.group, scope: scope, scopeTitle: scopeTitle) { id in
                    pendingSelection = id
                }
            }
        }
    }

    private var switchAccount: some View {
        Menu {
            Button("默认账户") { scope = GroupScope(category: .investment) }
            ForEach(brokers) { broker in
                Button(broker.name) { scope = GroupScope(category: .investment, investmentAccountID: broker.id) }
            }
        } label: {
            Label("切换账户", systemImage: "chevron.down")
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.appCard, in: Capsule())
        }
    }

    @ViewBuilder private var unassignedGroups: some View {
        let used = Set(groups.compactMap(\.legacyGroupID))
        let pending = groups.filter { $0.scopeKey.isEmpty && !$0.isLegacySource && !used.contains($0.id) }
        if !pending.isEmpty {
            Text("待认领的旧分组").font(.footnote).foregroundStyle(Color.appSecondaryText)
            SettingsCard {
                ForEach(pending) { group in
                    Button { editor = EditRequest(group: group) } label: {
                        SettingsRow(symbol: "folder", title: group.name) {
                            SettingsDisclosure(value: "移入此范围")
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var groupList: some View {
        let list = current
        if !list.isEmpty || selection != nil {
            SettingsCard {
                ForEach(list) { group in
                    if let selection {
                        choice(group.name, id: group.id, selection: selection)
                    } else {
                        groupRow(group)
                    }
                    if group.id != list.last?.id || selection != nil { SettingsDivider() }
                }
                if let selection { choice("未分组", id: nil, selection: selection) }
            }
        }
    }

    private func choice(_ name: String, id: UUID?, selection: Binding<UUID?>) -> some View {
        Button {
            selection.wrappedValue = id
            dismiss()
        } label: {
            SettingsRow(symbol: id == nil ? "square.stack" : "folder", title: name) {
                if selection.wrappedValue == id { Image(systemName: "checkmark.circle.fill") }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection.wrappedValue == id ? .isSelected : [])
    }

    private func groupRow(_ group: AssetGroup) -> some View {
        Button { editor = EditRequest(group: group) } label: {
            SettingsRow(symbol: "folder", title: group.name) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(Color.appSecondaryText)
                    .padding(5)
                    .draggable(group.id.uuidString)
            }
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { values, _ in
            guard let value = values.first, let id = UUID(uuidString: value),
                  let position = current.firstIndex(where: { $0.id == group.id }) else { return false }
            return reorder(id, at: position)
        }
        .contextMenu {
            if let index = current.firstIndex(where: { $0.id == group.id }) {
                Button("上移") { _ = reorder(group.id, at: index - 1) }.disabled(index == 0)
                Button("下移") { _ = reorder(group.id, at: index + 1) }.disabled(index == current.count - 1)
            }
        }
    }

    private func reorder(_ id: UUID, at index: Int) -> Bool {
        var list = current
        guard list.indices.contains(index), let old = list.firstIndex(where: { $0.id == id }) else { return false }
        let group = list.remove(at: old)
        list.insert(group, at: index)
        for (offset, element) in list.enumerated() { element.sortOrder = offset }
        do { try context.save(); return true }
        catch {
            context.rollback()
            self.error = error.localizedDescription
            return false
        }
    }
}

private struct GroupNameEditor: View {
    let group: AssetGroup?
    let scope: GroupScope
    let scopeTitle: String
    let didSave: (UUID) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirmingDelete = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("仅在\(scopeTitle)中可见") {
                    TextField("分组名称", text: $name)
                }
                if let group, !group.scopeKey.isEmpty {
                    Section {
                        Button("删除分组", role: .destructive) { confirmingDelete = true }
                    } footer: {
                        Text("明细会保留在当前范围的「未分组」中。")
                    }
                }
                if let error { Text(error).foregroundStyle(Color.appNegative) }
            }
            .navigationTitle(group == nil ? "新建分组" : "编辑分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() } }
            }
            .onAppear { name = group?.name ?? "" }
            .confirmationDialog("确认删除分组？", isPresented: $confirmingDelete) {
                Button("删除分组", role: .destructive) { save(delete: true) }
            }
        }
    }

    private func save(delete: Bool = false) {
        do {
            if delete, let group {
                try AssetOrganization.deleteGroup(group, scope: scope, in: context)
                try context.save()
                dismiss()
            } else {
                let result = try AssetOrganization.editGroup(group, name: name, scope: scope, in: context)
                try context.save()
                dismiss()
                didSave(result.id)
            }
        } catch {
            context.rollback()
            self.error = error.localizedDescription
        }
    }
}
