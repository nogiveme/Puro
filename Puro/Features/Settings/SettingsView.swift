import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import CloudKit

/// 外观、记账、隐私和数据交换。
struct SettingsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(PrivacyManager.self) private var privacyManager
    @Environment(ExchangeRateStore.self) private var exchangeRates
    @State private var csvPreview: CSVImportPreview?
    @State private var importResult: String?

    @AppStorage(SettingsKey.appearanceMode) private var appearance: AppearanceMode = .system
    @AppStorage(SettingsKey.fontSize) private var fontSize: AppFontSize = .system
    @AppStorage(SettingsKey.currencyCode) private var currency: AppCurrency = .cny
    @AppStorage(SettingsKey.accentTheme) private var accentRaw: String?
    @AppStorage(SettingsKey.privacyLockEnabled) private var privacyLockEnabled = true
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = ChangePalette.defaultRedUpGreenDown

    @State private var showThemes = false
    @State private var isImporting = false
    @State private var alertMessage = ""
    @State private var isShowingAlert = false

    private var accentTheme: AccentTheme { .stored(accentRaw) }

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
                .presentationDetents([.height(240), .large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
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
            Text(title).appFont(.footnote).foregroundStyle(Color.appSecondaryText).padding(.leading, 5)
            content()
        }
    }

    private func themeSwatch(_ theme: AccentTheme, size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        return shape.fill(theme.swatch)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.15)))
            .frame(width: size, height: size)
    }

    private var themePicker: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 16) {
                    ForEach(AccentTheme.allCases) { theme in
                        Button {
                            accentRaw = theme.rawValue
                        } label: {
                            themeSwatch(theme, size: 48)
                                .padding(5)
                                .overlay {
                                    if theme == accentTheme {
                                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                                            .strokeBorder(Color.appPrimaryText, lineWidth: 2)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(theme.title))
                        .accessibilityAddTraits(theme == accentTheme ? .isSelected : [])
                    }
                }
                .frame(maxWidth: 300)
                .padding(.vertical, 20)
            }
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
                    HStack(spacing: 6) {
                        themeSwatch(accentTheme, size: 24)
                        SettingsDisclosure()
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(accentTheme.title))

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
                    HStack(spacing: 6) {
                        CurrencyLabel(currency: currency).foregroundStyle(Color.appSecondaryText)
                        SettingsDisclosure()
                    }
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
                    HStack(spacing: 4) {
                        Text("1 CNY ≈")
                        Text(rate).privateAmount(width: 54, alignment: .leading)
                        Text("\(currency.rawValue) · \(quote.date)")
                    }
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
            Text("当前和历史金额均按 Frankfurter 参考汇率折算。记账和 CSV 导入仍使用人民币。")
        }
        .appFont(.caption)
        .foregroundStyle(Color.appSecondaryText)
        .padding(.horizontal, 4)
    }

    private var accountingCard: some View {
        SettingsCard {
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
            Button { isImporting = true } label: {
                SettingsRow(symbol: "square.and.arrow.down", title: "导入 CSV") { SettingsDisclosure() }
            }
            SettingsDivider()
            NavigationLink {
                CloudSyncView()
            } label: {
                SettingsRow(symbol: "icloud", title: "同步与备份") {
                    SettingsDisclosure(value: "iCloud")
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: CSV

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
}

private struct CloudSyncView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = "正在检查…"

    var body: some View {
        Form {
            Section {
                LabeledContent("iCloud 同步", value: status)
            } footer: {
                Text("请在系统设置中确认已登录 Apple 账户，并为 Puro 开启 iCloud。")
            }
        }
        .navigationTitle("同步与备份")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            guard !ModelContainerFactory.sharedStoreUnavailable,
                  FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier) != nil
            else {
                status = "暂不可用"
                return
            }
            let account = try? await CKContainer(identifier: AppGroup.cloudKitContainer).accountStatus()
            guard !Task.isCancelled else { return }
            switch account {
            case .available: status = "账户可用"
            case .noAccount: status = "未登录"
            case .restricted: status = "受限"
            case .temporarilyUnavailable: status = "暂不可用"
            default: status = "状态未知"
            }
        }
    }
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
