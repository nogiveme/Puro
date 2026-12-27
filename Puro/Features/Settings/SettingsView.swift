import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

/// 外观、记账、隐私和数据交换。
struct SettingsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(PrivacyManager.self) private var privacyManager
    @Environment(ExchangeRateStore.self) private var exchangeRates
    @State private var csvPreview: CSVImportPreview?
    @State private var importResult: String?
    @State private var showDataActions = false

    @AppStorage(SettingsKey.appearanceMode) private var appearance: AppearanceMode = .system
    @AppStorage(SettingsKey.fontSize) private var fontSize: AppFontSize = .system
    @AppStorage(SettingsKey.currencyCode) private var currency: AppCurrency = .cny
    @AppStorage(SettingsKey.accentTheme) private var accentRaw: String?
    @AppStorage(SettingsKey.privacyLockEnabled) private var privacyLockEnabled = true
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = false

    @State private var exportedFile: ExportedCSV?
    @State private var showThemes = false
    @State private var isImporting = false
    @State private var alertMessage = ""
    @State private var isShowingAlert = false

    private var accentTheme: AccentTheme { .stored(accentRaw) }

    private var sharedStoreConfigured: Bool {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppGroup.identifier
        ) != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                section("外观") {
                    appearanceCard
                    if currency != .cny { currencyDetails }
                }
                section("记账与隐私") { accountingCard }
                section("数据") { dataCard }
            }
            .padding(.top, 14)
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .appScreenBackground()
        .navigationTitle("设置")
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
        .confirmationDialog("导入与导出", isPresented: $showDataActions) {
            Button("从 CSV 导入") { isImporting = true }
            Button("导出 CSV") { exportCSV() }
        } message: {
            Text("导出账户明细、估值和分类定义，不包含流水、卡片照片或识别记录。")
        }
        .sheet(item: $csvPreview, onDismiss: {
            if let importResult {
                presentAlert(importResult)
                self.importResult = nil
            }
        }) { preview in
            CSVReviewView(preview: preview) { importResult = $0 }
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

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.footnote).foregroundStyle(Color.appSecondaryText).padding(.leading, 5)
            content()
        }
    }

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
                SettingsRow(symbol: "paintbrush", title: "外观与主题") {
                    SettingsDisclosure(value: accentTheme.title)
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Menu {
                Picker("显示模式", selection: $appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            } label: {
                SettingsRow(symbol: "sun.max", title: "显示模式") {
                    SettingsDisclosure(value: appearance.title)
                }
            }

            SettingsDivider()

            NavigationLink {
                FontSelectionView(fontSize: $fontSize)
            } label: {
                SettingsRow(symbol: "textformat.size", title: "字体大小") {
                    SettingsDisclosure(value: fontSize.title)
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Menu {
                Picker("涨跌颜色", selection: $redUpGreenDown) {
                    Text("绿涨红跌").tag(false)
                    Text("红涨绿跌").tag(true)
                }
            } label: {
                SettingsRow(symbol: "chart.line.uptrend.xyaxis", title: "涨跌颜色") {
                    SettingsDisclosure(value: redUpGreenDown ? "红涨绿跌" : "绿涨红跌")
                }
            }

            SettingsDivider()

            NavigationLink {
                CurrencySelectionView(currency: $currency)
            } label: {
                SettingsRow(symbol: "yensign.circle", title: "主币种") {
                    SettingsDisclosure(value: currency.settingsLabel)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("主币种")
            .accessibilityValue(Text(currency.title))
        }
        .menuIndicator(.hidden)
    }

    private var currencyDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let quote = exchangeRates.rate(for: currency) {
                    let rate = quote.rate.formatted(.number.precision(.fractionLength(0...6)))
                    Text("1 CNY ≈ \(rate) \(currency.rawValue) · \(quote.date)")
                        .monospacedDigit()
                } else {
                    Text(exchangeRates.refreshFailed ? "汇率获取失败，暂以人民币显示" : "正在获取汇率…")
                }
                Spacer(minLength: 4)
                if exchangeRates.isRefreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("刷新汇率") {
                        Task { await exchangeRates.refresh(for: currency, force: true) }
                    }
                    .foregroundStyle(accent)
                    .fixedSize()
                }
            }
            if exchangeRates.refreshFailed && exchangeRates.rate(for: currency) != nil {
                Text("刷新失败，正在使用上次的汇率。")
            }
            Text("当前和历史金额均按 Frankfurter 参考汇率折算。记账和 CSV 导入导出仍使用人民币。")
        }
        .font(.caption)
        .foregroundStyle(Color.appSecondaryText)
        .padding(.horizontal, 4)
    }

    private var accountingCard: some View {
        SettingsCard {
            Button { router.push(.capture) } label: {
                SettingsRow(symbol: "viewfinder", title: "智能识别与记账") { SettingsDisclosure() }
            }
            SettingsDivider()
            Button { router.push(.recurringRules) } label: {
                SettingsRow(symbol: "calendar", title: "自动记账与提醒") { SettingsDisclosure() }
            }
            SettingsDivider()
            NavigationLink {
                Form {
                    Section {
                        Toggle("隐私锁与后台遮罩", isOn: $privacyLockEnabled)
                    } footer: {
                        Text(privacyManager.biometricsAvailable
                             ? "退到后台后自动锁定，用面容或指纹解锁。"
                             : "当前设备未启用生物识别，无法使用隐私锁。")
                    }
                }
                .navigationTitle("隐私")
            } label: {
                SettingsRow(symbol: "lock", title: "隐私锁与后台遮罩") { SettingsDisclosure() }
            }
        }
        .buttonStyle(.plain)
    }

    private var dataCard: some View {
        SettingsCard {
            CardLibraryButton(settingsRow: true)
            SettingsDivider()
            Button { showDataActions = true } label: {
                SettingsRow(symbol: "arrow.left.arrow.right", title: "导入与导出") { SettingsDisclosure() }
            }
            SettingsDivider()
            NavigationLink {
                Form {
                    Section("iCloud") {
                        LabeledContent("共享容器", value: sharedStoreConfigured ? "已配置" : "未配置")
                        if ModelContainerFactory.sharedStoreUnavailable {
                            Text("共享账本暂不可用，重启后再检查。")
                        }
                    }
                    Section("CSV") {
                        Text("CSV 用于交换当前明细与分类，不含历史流水，无法恢复完整账本。")
                    }
                }
                .navigationTitle("同步与备份")
            } label: {
                SettingsRow(symbol: "square.3.layers.3d", title: "同步与备份") { SettingsDisclosure() }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: CSV

    private func exportCSV() {
        let name = "Puro-\(Self.fileStamp()).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            let csv = try CSVService.export(context: context)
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
            csvPreview = try CSVService.preview(text: text, context: context)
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
    .environment(ExchangeRateStore())
    .modelContainer(PreviewSeeder.previewContainer())
}
