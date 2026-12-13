import SwiftUI
import SwiftData

/// 屏 7：设置中心。
struct SettingsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.appAccent) private var accent
    @Query(sort: \AssetGroup.sortOrder) private var groups: [AssetGroup]
    @Query(sort: \RecurringRule.title) private var rules: [RecurringRule]

    @AppStorage(SettingsKey.appearanceMode) private var appearanceRaw: String = AppearanceMode.system.rawValue
    @AppStorage(SettingsKey.accentTheme) private var accentRaw: String = AccentTheme.purple.rawValue
    @AppStorage(SettingsKey.privacyLockEnabled) private var privacyLockEnabled = true

    @State private var comingSoon: ComingSoonTopic?

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    private var accentTheme: AccentTheme {
        AccentTheme(rawValue: accentRaw) ?? .purple
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("设置")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Color.appPrimaryText)
                    .padding(.top, 4)

                appearanceCard
                autoCard
                privacyCard
                syncCard
                analysisCard

                VStack(spacing: 4) {
                    Text("Puro v1.0")
                    Text("Phase 1 · 界面复刻")
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.appTertiaryText)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .appScreenBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton(label: "")
            }
        }
        .sheet(item: $comingSoon) { topic in
            ComingSoonView(topic: topic, accent: accent) {
                comingSoon = nil
            }
            .presentationDetents([.height(280)])
            .presentationCornerRadius(Theme.Radius.sheet)
            .presentationBackground(Color.appBackground)
        }
    }

    // MARK: Cards

    private var appearanceCard: some View {
        SettingsCard {
            SettingsRow(symbol: "paintbrush.fill", title: "外观与主题", tint: AccentTheme.purple.color) {
                HStack(spacing: 8) {
                    ForEach(AccentTheme.allCases) { theme in
                        Button {
                            accentRaw = theme.rawValue
                        } label: {
                            Circle()
                                .fill(theme.color)
                                .frame(width: 15, height: 15)
                                .overlay {
                                    if accentTheme == theme {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("主题色 \(theme.rawValue)")
                    }
                }
            }

            SettingsDivider()

            SettingsRow(symbol: "circle.lefthalf.filled", title: "显示模式", tint: AccentTheme.blue.color) {
                Menu {
                    ForEach(AppearanceMode.allCases) { mode in
                        Button(mode.title) {
                            appearanceRaw = mode.rawValue
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(appearance.title)
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appSecondaryText)
                        SettingsChevron()
                    }
                }
            }

            SettingsDivider()

            SettingsRow(symbol: "yensign.circle.fill", title: "主币种", tint: AccentTheme.orange.color) {
                Text("CNY")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.appSecondaryText)
            }

            SettingsDivider()

            Button {
                comingSoon = .groups
            } label: {
                SettingsRow(symbol: "square.grid.2x2.fill", title: "自定义分组", tint: AccentTheme.pink.color) {
                    HStack(spacing: 4) {
                        Text("\(groups.count) 组")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appSecondaryText)
                        SettingsChevron()
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var autoCard: some View {
        SettingsCard {
            Button {
                comingSoon = .recurring
            } label: {
                SettingsRow(symbol: "calendar.badge.clock", title: "自动记账与提醒", tint: AccentTheme.orange.color) {
                    HStack(spacing: 4) {
                        Text("\(rules.count) 条规则")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appSecondaryText)
                        SettingsChevron()
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var privacyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsCard {
                SettingsRow(symbol: "faceid", title: "Face ID 与隐私模糊", tint: AccentTheme.green.color) {
                    Toggle("隐私锁", isOn: $privacyLockEnabled)
                        .labelsHidden()
                        .tint(accent)
                }
            }
            Text("Phase 5 启用真实 Face ID 解锁与后台高斯模糊")
                .font(.system(size: 11))
                .foregroundStyle(Color.appTertiaryText)
                .padding(.leading, 4)
        }
    }

    private var syncCard: some View {
        SettingsCard {
            SettingsRow(symbol: "icloud.fill", title: "iCloud 同步与备份", tint: AccentTheme.blue.color) {
                Text("Phase 5")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.appTertiaryText)
            }
            SettingsDivider()
            SettingsRow(symbol: "square.and.arrow.up.fill", title: "CSV 数据导出", tint: Color(light: 0x8E8E93, dark: 0x8E8E99)) {
                Text("Phase 4")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.appTertiaryText)
            }
        }
    }

    private var analysisCard: some View {
        SettingsCard {
            Button {
                router.push(.trend)
            } label: {
                SettingsRow(symbol: "chart.line.uptrend.xyaxis", title: "净资产走势", tint: AccentTheme.purple.color) {
                    SettingsChevron()
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Button {
                router.push(.allocation)
            } label: {
                SettingsRow(symbol: "chart.pie.fill", title: "资产分配", tint: AccentTheme.blue.color) {
                    SettingsChevron()
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Coming soon

    enum ComingSoonTopic: String, Identifiable {
        case groups
        case recurring

        var id: String { rawValue }

        var title: String {
            switch self {
            case .groups: "自定义分组"
            case .recurring: "自动记账与提醒"
            }
        }

        var message: String {
            switch self {
            case .groups: "Phase 4 支持新建、重命名与配色管理。"
            case .recurring: "Phase 2 起按规则自动生成流水并执行。"
            }
        }
    }
}

private struct ComingSoonView: View {
    let topic: SettingsView.ComingSoonTopic
    let accent: Color
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(accent.opacity(0.14))
                .frame(width: 52, height: 52)
                .overlay(
                    Image(systemName: "hammer.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(accent)
                )

            Text(topic.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.appPrimaryText)

            Text(topic.message)
                .font(.system(size: 13))
                .foregroundStyle(Color.appSecondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)

            Button(action: dismiss) {
                Text("知道了")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(24)
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environment(AppRouter())
    .modelContainer(PreviewSeeder.previewContainer())
}
