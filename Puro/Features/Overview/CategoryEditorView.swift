import SwiftData
import SwiftUI

struct CategoryEditorView: View {
    let category: CustomAssetCategory?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Query(sort: \CustomAssetCategory.sortOrder) private var all: [CustomAssetCategory]
    @State private var name: String
    @State private var symbol: String
    @State private var position: Int?
    @State private var error: String?
    @State private var confirmArchive = false

    private static let symbols = [
        ("diamond", "钻石"), ("shippingbox", "箱子"), ("star", "星标"), ("photo", "照片"),
        ("camera", "相机"), ("car", "汽车"), ("house", "房屋"), ("wrench", "工具"),
        ("applewatch", "手表"), ("laptopcomputer", "电脑")
    ]

    init(category: CustomAssetCategory?) {
        self.category = category
        _name = State(initialValue: category?.name ?? "")
        _symbol = State(initialValue: category?.symbolName ?? "diamond")
    }

    private var active: [CustomAssetCategory] {
        all.filter { !$0.isArchived }.sorted {
            $0.sortOrder == $1.sortOrder ? $0.id.uuidString < $1.id.uuidString : $0.sortOrder < $1.sortOrder
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: symbol)
                        .font(.system(size: 39, weight: .regular))
                        .frame(width: 84, height: 84)
                        .background(Color.appCard, in: RoundedRectangle(cornerRadius: 26))
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 8)
                    SettingsCard {
                        HStack {
                            Text("类型名称")
                            TextField("比如 收藏品", text: $name)
                                .multilineTextAlignment(.trailing)
                                .autocorrectionDisabled()
                        }
                        .frame(minHeight: 56)
                    }
                    subtitle("图标")
                    symbolGrid
                    subtitle("首页预览")
                    CategoryCard(category: .fixed, amount: 0, hidden: false, customTitle: name.isEmpty ? "新类型" : name)
                    if let category {
                        editingControls(category)
                    } else {
                        subtitle("新类型会显示在首页，并拥有独立的分组和明细。")
                        archivedCategories
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(Color.appNegative) }
                }
                .foregroundStyle(Color.appPrimaryText)
                .padding(Theme.Spacing.screen)
            }
            .scrollDismissesKeyboard(.interactively)
            .appScreenBackground()
            .navigationTitle(category == nil ? "新建资产类型" : "编辑资产类型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commit { try save() } }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                }
            }
        }
    }

    private func subtitle(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Color.appSecondaryText).padding(.leading, 3)
    }

    private var symbolGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
            ForEach(Self.symbols, id: \.0) { item in
                let selected = symbol == item.0
                Button { symbol = item.0 } label: {
                    Image(systemName: item.0)
                        .font(.system(size: 23))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(selected ? onAccent : Color.appPrimaryText)
                        .background(selected ? accent : Color.appCard, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.1)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var archivedCategories: some View {
        let archived = all.filter(\.isArchived)
        if !archived.isEmpty {
            subtitle("已归档")
            SettingsCard {
                ForEach(archived) { item in
                    Button {
                        commit { item.isArchived = false }
                    } label: {
                        SettingsRow(symbol: item.symbolName, title: item.name) {
                            SettingsDisclosure(value: "恢复")
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func editingControls(_ item: CustomAssetCategory) -> some View {
        let categories = active
        if let old = categories.firstIndex(where: { $0.id == item.id }), categories.count > 1 {
            let selected = Binding<Int>(get: { position ?? old }, set: { position = $0 })
            Stepper("自定义类型排序  \(selected.wrappedValue + 1) / \(categories.count)",
                    value: selected, in: 0...(categories.count - 1))
                .padding(14).appCardStyle()
        }
        Button("归档资产类型", role: .destructive) { confirmArchive = true }
            .padding(14).frame(maxWidth: .infinity).appCardStyle()
            .confirmationDialog("归档后可在新建资产类型时恢复。", isPresented: $confirmArchive) {
                Button("归档", role: .destructive) {
                    commit { try AssetOrganization.archiveCategory(item, in: context) }
                }
            }
    }

    private func commit(_ operation: () throws -> Void) {
        do {
            try operation()
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            self.error = error.localizedDescription
        }
    }

    private func save() throws {
        var categories = active
        let edited = try AssetOrganization.editCategory(category, name: name, symbol: symbol, in: context)
        if let position, let old = categories.firstIndex(where: { $0.id == edited.id }) {
            categories.remove(at: old)
            categories.insert(edited, at: min(position, categories.count))
            for (order, item) in categories.enumerated() { item.sortOrder = order }
        }
    }
}
