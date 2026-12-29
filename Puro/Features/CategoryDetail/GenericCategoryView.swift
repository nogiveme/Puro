import SwiftUI
import SwiftData

/// 估值明细、应收、负债共用分类导航。金额和分组仅统计当前范围。
struct GenericCategoryView: View {
    let category: AssetCategory
    var customCategoryID: UUID? = nil

    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Query private var customCategories: [CustomAssetCategory]
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @State private var editor: AccountEditorTarget?
    @State private var detailID: UUID?
    @State private var groups = false
    @State private var search = ""
    @State private var searching = false
    @State private var person: String?
    @State private var showClosed = false

    private var fixed: Bool { category == .fixed }
    private var debt: Bool { category == .liability }
    private var scope: GroupScope { GroupScope(category: category, customCategoryID: customCategoryID) }
    private var title: String {
        guard let id = customCategoryID else { return category.title }
        return customCategories.first { $0.id == id }?.name ?? "待同步分类"
    }
    private var addTitle: String { fixed ? "新增明细" : "新增" + category.title }
    private var closedLabel: String { fixed ? "已处置" : "已结清" }
    private var partyLabel: String { debt ? "债权人" : "欠款人" }
    private var inScope: [AssetAccount] {
        accounts.filter { scope.includes($0) && (!$0.isArchived || $0.disposedAt != nil) }
    }

    private func closed(_ item: AssetAccount) -> Bool {
        fixed ? item.disposedAt != nil : item.balance == 0
    }

    private var people: [String] {
        Set(inScope.compactMap(\.counterparty).filter { !$0.isEmpty }).sorted()
    }
    private var filtered: [AssetAccount] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return inScope.filter { item in
            guard person == nil || item.counterparty == person else { return false }
            return text.isEmpty || [item.name, item.counterparty ?? "", item.fixedTypeName ?? "", item.note, item.groupName]
                .contains { $0.localizedCaseInsensitiveContains(text) }
        }
    }
    private var current: [AssetAccount] { filtered.filter { !closed($0) } }
    private var history: [AssetAccount] { filtered.filter { closed($0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                if customCategoryID == nil {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        AssetSearchField(prompt: searchPrompt, text: $search)
                    }
                } else {
                    header
                    if searching { searchField }
                }
                if person != nil { clearParty }
                GroupSections(scope: scope, accounts: current, onAdd: add) { items in
                    if !items.isEmpty { rows(items) }
                }
                if current.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: fixed ? "shippingbox" : "person")
                            .appSymbol(.placeholder)
                        Text(search.isEmpty && person == nil ? (category == .fixed ? "还没有明细" : "暂无未结明细") : "没有符合条件的明细")
                            .appFont(.subheadline)
                    }
                    .foregroundStyle(Color.appSecondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                }
                if !history.isEmpty {
                    DisclosureGroup(isExpanded: $showClosed) {
                        rows(history).padding(.top, 8)
                    } label: {
                        Text("\(closedLabel)（\(history.count)）").appFont(.sectionTitle)
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.top, customCategoryID == nil ? 8 : 12)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(customCategoryID == nil ? .interactively : .automatic)
        .appScreenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { actions }
        }
        .safeAreaInset(edge: .bottom) {
            BusinessPrimaryButton(title: addTitle, symbol: "plus") { add(nil) }
        }
        .sheet(item: $editor) { target in
            AccountEditorView(
                category: target.category, account: target.account, customCategoryID: customCategoryID,
                initialGroupID: target.initialGroupID
            )
            .presentationBackground(Color.appBackground)
        }
        .sheet(isPresented: $groups) { GroupsView(scope: scope) }
        .navigationDestination(item: $detailID) { id in
            BusinessDetailView(itemID: id)
        }
    }

    private var header: some View {
        let builtIn = customCategoryID == nil
        return VStack(alignment: builtIn ? .leading : .center, spacing: builtIn ? 4 : 7) {
            Text(fixed ? "当前估值" : debt ? "待还总额" : "待收总额")
                .appFont(.subheadline)
                .foregroundStyle(Color.appSecondaryText)
            AmountText(value: current.reduce(0) { $0 + $1.balance }, style: .hero, hidden: hidden)
        }
        .frame(maxWidth: .infinity, alignment: builtIn ? .leading : .center)
        .padding(.vertical, builtIn ? 0 : 18)
    }

    private var actions: some View {
        Menu {
            if customCategoryID != nil {
                Button {
                    searching.toggle()
                    search = ""
                } label: { Label(searching ? "关闭搜索" : "搜索", systemImage: "magnifyingglass") }
            }
            Button { groups = true } label: { Label("管理分组", systemImage: "folder") }
            if !fixed {
                Menu("按" + partyLabel + "查看") {
                    Button("全部") { person = nil }
                    ForEach(people, id: \.self) { name in Button(name) { person = name } }
                }
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 34, height: 34)
        }
        .accessibilityLabel("更多操作")
    }

    private var searchPrompt: String { fixed ? "搜索物品、类型或分组" : "搜索\(partyLabel)、事由或分组" }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass")
            TextField(searchPrompt, text: $search)
            Button("取消") { searching = false; search = "" }
        }
        .appFont(.subheadline)
        .foregroundStyle(Color.appSecondaryText)
        .padding(12)
        .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 13))
    }

    private var clearParty: some View {
        Button { person = nil } label: {
            Label(person ?? "", systemImage: "xmark.circle")
                .appFont(.subheadline)
                .foregroundStyle(Color.appPrimaryText)
                .padding(10)
                .background(Color.appCard, in: Capsule())
        }
        .accessibilityHint("清除筛选")
    }

    private func rows(_ items: [AssetAccount]) -> some View {
        BusinessPanel {
            ForEach(items) { item in
                Button {
                    detailID = item.id
                } label: { row(item) }
                .buttonStyle(.plain)
                if item.id != items.last?.id { Divider() }
            }
        }
    }

    private func row(_ item: AssetAccount) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbolName)
                .appSymbol(.action)
                .frame(width: 36, height: 36)
                .background(Color.appBackground, in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            ValueRow(
                label: VStack(alignment: .leading, spacing: 4) {
                    Text(item.businessTitle).appFont(.listTitle)
                    HStack {
                        Text(fixed ? (item.fixedTypeName ?? title) : item.counterparty == nil ? "待核对" : item.name)
                            .foregroundStyle(Color.appSecondaryText)
                        if item.overdue { Text("逾期").foregroundStyle(Color.appNegative) }
                    }
                    .appFont(.footnote)
                },
                value: AmountText(value: item.balance, style: .row, hidden: hidden)
            )
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func add(_ groupID: UUID?) {
        editor = AccountEditorTarget(category: category, account: nil, initialGroupID: groupID)
    }
}

struct AssetSearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.appSecondaryText)
            TextField(prompt, text: $text)
                .appFont(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.appTertiaryText)
                }
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 13))
    }
}

#Preview {
    NavigationStack {
        GenericCategoryView(category: .liability)
    }
    .modelContainer(PreviewSeeder.previewContainer())
}
