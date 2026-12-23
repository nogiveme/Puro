import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

/// 屏 7：设置中心（外观、涨跌颜色、分组、自动记账、隐私、数据）。
struct SettingsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(PrivacyManager.self) private var privacyManager
    @Query(sort: \AssetGroup.sortOrder) private var groups: [AssetGroup]
    @Query(sort: \RecurringRule.title) private var rules: [RecurringRule]
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]

    @AppStorage(SettingsKey.appearanceMode) private var appearanceRaw: String = AppearanceMode.system.rawValue
    @AppStorage(SettingsKey.accentTheme) private var accentRaw: String = AccentTheme.iris.rawValue
    @AppStorage(SettingsKey.privacyLockEnabled) private var privacyLockEnabled = true
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = false

    @State private var exportedFile: ExportedCSV?
    @State private var showThemes = false
    @State private var isImporting = false
    @State private var alertMessage = ""
    @State private var isShowingAlert = false

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    private var sharedStoreConfigured: Bool {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppGroup.identifier
        ) != nil
    }

    private var accentTheme: AccentTheme {
        AccentTheme(rawValue: accentRaw) ?? .iris
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("设置")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Color.appPrimaryText)
                    .padding(.top, 4)

                appearanceCard
                groupingCard
                privacyCard
                dataCard
                analysisCard

                VStack(spacing: 4) {
                    Text("Puro v1.0")
                    Text("Phase 5 · 隐私锁与 iCloud 同步")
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
        .sheet(isPresented: $showThemes) {
            themePicker
                .presentationDetents([.height(380), .large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
        .sheet(item: $exportedFile) { file in
            ShareSheet(items: [file.url])
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.commaSeparatedText, .plainText]
        ) { result in
            switch result {
            case .success(let url):
                Task { @MainActor in
                    importCSV(at: url)
                }
            case .failure(let error):
                let nsError = error as NSError
                if nsError.domain == NSCocoaErrorDomain,
                   nsError.code == NSUserCancelledError {
                    return
                }
                let message = error.localizedDescription
                Task { @MainActor in
                    presentAlert("导入失败：\(message)")
                }
            }
        }
        .alert("提示", isPresented: $isShowingAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }

    // MARK: Cards

    private var themePicker: some View {
        NavigationStack {
            List(AccentTheme.allCases) { theme in
                Button {
                    accentRaw = theme.rawValue
                } label: {
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(theme.swatch)
                            .frame(width: 32, height: 32)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.12)))
                        Text(theme.title).foregroundStyle(Color.appPrimaryText)
                        Spacer()
                        if theme == accentTheme {
                            Image(systemName: "checkmark").foregroundStyle(accent)
                        }
                    }
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(theme == accentTheme ? .isSelected : [])
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowBackground(Color.appCard)
            }
            .scrollContentBackground(.hidden)
            .appScreenBackground()
            .navigationTitle("外观与主题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showThemes = false }
                }
            }
        }
    }

    private var appearanceCard: some View {
        SettingsCard {
            Button {
                showThemes = true
            } label: {
                SettingsRow(symbol: "paintbrush.fill", title: "外观与主题", tint: accent) {
                    Text(accentTheme.title).foregroundStyle(Color.appSecondaryText)
                    SettingsChevron()
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            SettingsRow(symbol: "circle.lefthalf.filled", title: "显示模式", tint: AccentTheme.iris.color) {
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

            SettingsRow(symbol: "arrow.up.arrow.down", title: "涨跌颜色", tint: AccentTheme.coral.color) {
                Menu {
                    Button("绿涨红跌") { redUpGreenDown = false }
                    Button("红涨绿跌") { redUpGreenDown = true }
                } label: {
                    HStack(spacing: 4) {
                        Text(redUpGreenDown ? "红涨绿跌" : "绿涨红跌")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appSecondaryText)
                        SettingsChevron()
                    }
                }
            }

            SettingsDivider()

            SettingsRow(symbol: "yensign.circle.fill", title: "主币种", tint: AccentTheme.ivory.color) {
                Text("CNY")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.appSecondaryText)
            }
        }
    }

    private var groupingCard: some View {
        SettingsCard {
            Button {
                router.push(.groups)
            } label: {
                SettingsRow(symbol: "square.grid.2x2.fill", title: "自定义分组", tint: AccentTheme.taupe.color) {
                    HStack(spacing: 4) {
                        Text("\(groups.count) 组")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appSecondaryText)
                        SettingsChevron()
                    }
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Button {
                router.push(.recurringRules)
            } label: {
                SettingsRow(symbol: "calendar.badge.clock", title: "自动记账与提醒", tint: AccentTheme.coral.color) {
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
                SettingsRow(symbol: "faceid", title: "Face ID 与隐私模糊", tint: AccentTheme.ivory.color) {
                    Toggle("隐私锁", isOn: $privacyLockEnabled)
                        .labelsHidden()
                        .tint(accent)
                }
            }
            Text(
                privacyManager.biometricsAvailable
                    ? "Face ID 已可用：退到后台会自动模糊并锁定"
                    : "Face ID 未启用：需在 Mac 的 Xcode 中添加 NSFaceIDUsageDescription"
            )
            .font(.system(size: 11))
            .foregroundStyle(Color.appTertiaryText)
            .padding(.leading, 4)
        }
    }

    private var dataCard: some View {
        SettingsCard {
            Button {
                exportCSV()
            } label: {
                SettingsRow(symbol: "square.and.arrow.up.fill", title: "CSV 数据导出", tint: AccentTheme.iris.color) {
                    HStack(spacing: 4) {
                        Text("\(accounts.count) 个账户")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appSecondaryText)
                        SettingsChevron()
                    }
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Button {
                isImporting = true
            } label: {
                SettingsRow(symbol: "square.and.arrow.down.fill", title: "CSV 数据导入", tint: AccentTheme.ivory.color) {
                    SettingsChevron()
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            SettingsRow(symbol: "icloud.fill", title: "iCloud 同步与备份", tint: AccentTheme.iris.color) {
                Text(sharedStoreConfigured ? "已配置" : "需配置")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        sharedStoreConfigured ? Color.appPositive : Color.appTertiaryText
                    )
            }
        }
    }

    private var analysisCard: some View {
        SettingsCard {
            Button {
                router.push(.trend)
            } label: {
                SettingsRow(symbol: "chart.line.uptrend.xyaxis", title: "净资产走势", tint: AccentTheme.iris.color) {
                    SettingsChevron()
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Button {
                router.push(.allocation)
            } label: {
                SettingsRow(symbol: "chart.pie.fill", title: "资产分配", tint: AccentTheme.iris.color) {
                    SettingsChevron()
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: CSV

    private func exportCSV() {
        let csv = CSVService.export(accounts: accounts)
        let name = "Puro-\(Self.fileStamp()).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try Data(csv.utf8).write(to: url, options: .atomic)
            exportedFile = ExportedCSV(url: url)
        } catch {
            presentAlert("导出失败：\(error.localizedDescription)")
        }
    }

    private func importCSV(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) else {
                presentAlert("CSV 文件需要 UTF-8 编码")
                return
            }
            let count = try CSVService.importAccounts(from: text, context: context)
            presentAlert(count > 0 ? "已导入 \(count) 个账户" : "没有可导入的账户")
        } catch {
            presentAlert("导入失败：\(error.localizedDescription)")
        }
    }

    private func presentAlert(_ message: String) {
        alertMessage = message
        isShowingAlert = true
    }

    private static func fileStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter.string(from: Date())
    }
}

private struct ExportedCSV: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environment(AppRouter())
    .environment(PrivacyManager())
    .modelContainer(PreviewSeeder.previewContainer())
}
