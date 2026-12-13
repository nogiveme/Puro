import SwiftUI
import Foundation

enum InstitutionSelection {
    case preset(InstitutionPreset)
    case custom(String)
}

/// 机构选择列表：搜索框 + 图标列表，顶部始终保留“自定义”入口。
struct InstitutionPickerView: View {
    let currentName: String
    let onSelect: (InstitutionSelection) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    @State private var query = ""

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredPresets: [InstitutionPreset] {
        guard !trimmedQuery.isEmpty else { return InstitutionCatalog.presets }
        return InstitutionCatalog.presets.filter {
            $0.name.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var customTitle: String {
        trimmedQuery.isEmpty
            ? "自定义机构（手动输入）"
            : "使用自定义「\(trimmedQuery)」"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                    .padding(.horizontal, Theme.Spacing.screen)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                ScrollView {
                    VStack(spacing: 0) {
                        Button {
                            select(.custom(trimmedQuery))
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(Color.appElevated)
                                    Image(systemName: "square.and.pencil")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Color.appSecondaryText)
                                }
                                .frame(width: 34, height: 34)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(customTitle)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(Color.appPrimaryText)
                                    Text("列表没有覆盖时使用，可手动输入名称")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.appSecondaryText)
                                }

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.appTertiaryText)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        SettingsDivider()

                        ForEach(filteredPresets) { preset in
                            Button {
                                select(.preset(preset))
                            } label: {
                                presetRow(preset)
                            }
                            .buttonStyle(.plain)

                            if preset.id != filteredPresets.last?.id {
                                SettingsDivider()
                            }
                        }

                        if filteredPresets.isEmpty {
                            Text("没有匹配的机构，可直接使用上方自定义")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.appSecondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                        }
                    }
                    .background(
                        Color.appCard,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .shadow(color: Color.black.opacity(0.05), radius: 16, x: 0, y: 8)
                    .padding(.horizontal, Theme.Spacing.screen)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
            }
            .appScreenBackground()
            .navigationTitle("选择机构")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.appBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") {
                        dismiss()
                    }
                    .foregroundStyle(Color.appSecondaryText)
                }
            }
        }
        .tint(accent)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Color.appSecondaryText)
            TextField("搜索机构名称", text: $query)
                .font(.system(size: 15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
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
        .padding(.vertical, 10)
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func presetRow(_ preset: InstitutionPreset) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(hexString: preset.brandHex).opacity(0.14))
                Image(systemName: preset.symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hexString: preset.brandHex))
            }
            .frame(width: 34, height: 34)

            Text(preset.name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.appPrimaryText)

            Spacer()

            if preset.name == currentName {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func select(_ selection: InstitutionSelection) {
        onSelect(selection)
        dismiss()
    }
}

#Preview {
    InstitutionPickerView(currentName: "招商银行") { _ in }
        .environment(\.appAccent, AccentTheme.purple.color)
}
