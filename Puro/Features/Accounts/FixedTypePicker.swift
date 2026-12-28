import SwiftData
import SwiftUI

struct FixedTypeOption: Identifiable {
    let name: String
    let symbol: String
    var id: String { name }

    init(_ name: String, _ symbol: String) {
        self.name = name
        self.symbol = symbol
    }

    static let presets: [Self] = [
        Self("房产", "house"), Self("汽车", "car"), Self("车位", "parkingsign.square"),
        Self("摩托车", "motorcycle"), Self("自行车", "bicycle"), Self("电子设备", "laptopcomputer"),
        Self("摄影器材", "camera"), Self("家具家电", "sofa"), Self("工具设备", "wrench"),
        Self("珠宝腕表", "applewatch"), Self("艺术收藏", "photo"), Self("其他", "shippingbox")
    ]
}

/// 进入新增固定资产时先选择类型。自定义物品类型只在此处可用。
struct FixedTypePicker: View {
    let selected: String
    let close: () -> Void
    let choose: (FixedTypeOption) -> Void
    @Query(sort: \FixedAssetKind.sortOrder) private var kinds: [FixedAssetKind]
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var query = ""
    @State private var creating = false

    private var filter: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var grid: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: textSize.isAccessibilitySize ? 2 : 3)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("搜索资产类型", text: $query)
                            .autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel("清除搜索")
                        }
                    }
                    .appFont(.subheadline)
                    .foregroundStyle(Color.appSecondaryText)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 14))
                    tiles(FixedTypeOption.presets)
                    BusinessPanel(title: "自定义") {
                        Button { creating = true } label: {
                            BusinessRow(title: "新建实物类型", symbol: "plus") {
                                Image(systemName: "chevron.right").foregroundStyle(Color.appTertiaryText)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    tiles(kinds.map { FixedTypeOption($0.name, $0.symbolName) })
                }
                .padding(.horizontal, Theme.Spacing.screen)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .appScreenBackground()
            .navigationTitle("资产类型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: close) { Image(systemName: "chevron.left") }
                        .accessibilityLabel("返回")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { creating = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("新建实物类型")
                }
            }
            .sheet(isPresented: $creating) {
                FixedTypeEditor(initialName: filter, choose: choose)
            }
        }
        .tint(accent)
    }

    private func tiles(_ options: [FixedTypeOption]) -> some View {
        LazyVGrid(columns: grid, spacing: 10) {
            ForEach(options.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }) { option in
                Button { choose(option) } label: {
                    VStack(spacing: 9) {
                        Image(systemName: option.symbol).appSymbol(.feature)
                        Text(option.name).appFont(.sectionTitle)
                    }
                    .padding(5)
                    .frame(maxWidth: .infinity, minHeight: 86)
                    .foregroundStyle(selected == option.name ? onAccent : Color.appPrimaryText)
                    .background(selected == option.name ? accent : Color.appCard, in: RoundedRectangle(cornerRadius: 17))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected == option.name ? .isSelected : [])
            }
        }
    }
}

private struct FixedTypeEditor: View {
    let choose: (FixedTypeOption) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @State private var name: String
    @State private var icon = "diamond"
    @State private var error: String?
    private let icons = ["diamond", "shippingbox", "star", "photo", "camera", "car", "house", "wrench", "applewatch", "laptopcomputer", "music.note", "guitars"]

    init(initialName: String, choose: @escaping (FixedTypeOption) -> Void) {
        _name = State(initialValue: initialName)
        self.choose = choose
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    BusinessSymbol(symbol: icon)
                    BusinessPanel {
                        BusinessField(title: "类型名称", placeholder: "比如 乐器", text: $name)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 10)], spacing: 10) {
                        ForEach(icons, id: \.self) { item in
                            Button { icon = item } label: {
                                Image(systemName: item)
                                    .appSymbol(.action)
                                    .frame(maxWidth: .infinity, minHeight: 54)
                                    .foregroundStyle(icon == item ? onAccent : Color.appPrimaryText)
                                    .background(icon == item ? accent : Color.appCard, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(icon == item ? .isSelected : [])
                        }
                    }
                    BusinessPanel(title: "类型预览") {
                        BusinessRow(title: name.isEmpty ? "新类型" : name, symbol: icon) {
                            AmountText(value: 0, style: .row)
                        }
                    }
                    Text("只在固定资产内可见。").appFont(.footnote).foregroundStyle(Color.appSecondaryText)
                    if let error { Text(error).foregroundStyle(Color.appNegative) }
                }
                .padding(Theme.Spacing.screen)
            }
            .appScreenBackground()
            .navigationTitle("新建实物类型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { BusinessToolbar(save: save) }
        }
        .tint(accent)
    }

    private func save() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { error = "请填写类型名称。"; return }
        do {
            let edit = ModelContext(context.container)
            edit.autosaveEnabled = false
            let list = try edit.fetch(FetchDescriptor<FixedAssetKind>())
            guard !FixedTypeOption.presets.contains(where: { $0.name == clean }),
                  !list.contains(where: { $0.name == clean }) else {
                error = "已有同名实物类型。"
                return
            }
            edit.insert(FixedAssetKind(name: clean, symbolName: icon, sortOrder: (list.map(\.sortOrder).max() ?? -1) + 1))
            try edit.save()
            dismiss()
            choose(FixedTypeOption(clean, icon))
        } catch {
            self.error = error.localizedDescription
        }
    }
}
