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
    @Environment(ExchangeRateStore.self) private var exchangeRates
    @Query(sort: \AssetGroup.sortOrder) private var groups: [AssetGroup]
    @Query(sort: \RecurringRule.title) private var rules: [RecurringRule]
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]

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
            VStack(alignment: .leading, spacing: 18) {
                Text("设置")
                    .font(.largeTitle.bold())
                    .foregroundStyle(Color.appPrimaryText)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 6) {
                    appearanceCard
                    if currency != .cny {
                        currencyDetails
                    }
                }
                groupingCard
                privacyCard
                dataCard
                analysisCard

                VStack(spacing: 4) {
                    Text("Puro v1.0")
                    Text("Phase 5 · 隐私锁与 iCloud 同步")
                }
                .font(.caption)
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
                SettingsRow(symbol: "paintbrush.fill", title: "外观与主题") {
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
                SettingsRow(symbol: "circle.lefthalf.filled", title: "显示模式") {
                    SettingsDisclosure(value: appearance.title)
                }
            }

            SettingsDivider()

            Menu {
                Picker("字体大小", selection: $fontSize) {
                    ForEach(AppFontSize.allCases, id: \.self) { size in
                        Text(size.title).tag(size)
                    }
                }
            } label: {
                SettingsRow(symbol: "textformat.size", title: "字体大小") {
                    SettingsDisclosure(value: fontSize.title)
                }
            }

            SettingsDivider()

            Menu {
                Picker("涨跌颜色", selection: $redUpGreenDown) {
                    Text("绿涨红跌").tag(false)
                    Text("红涨绿跌").tag(true)
                }
            } label: {
                SettingsRow(symbol: "arrow.up.arrow.down", title: "涨跌颜色") {
                    SettingsDisclosure(value: redUpGreenDown ? "红涨绿跌" : "绿涨红跌")
                }
            }

            SettingsDivider()

            Menu {
                Picker("主币种", selection: $currency) {
                    ForEach(AppCurrency.allCases) { item in
                        Text(verbatim: item.standaloneSymbol)
                            .accessibilityLabel(Text(item.title))
                            .tag(item)
                    }
                }
            } label: {
                SettingsRow(symbol: "banknote.fill", title: "主币种") {
                    SettingsDisclosure(value: currency.standaloneSymbol)
                }
            }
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

    private var groupingCard: some View {
        SettingsCard {
            Button {
                router.push(.groups)
            } label: {
                SettingsRow(symbol: "square.grid.2x2.fill", title: "自定义分组") {
                    SettingsDisclosure(value: "\(groups.count) 组")
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Button {
                router.push(.recurringRules)
            } label: {
                SettingsRow(symbol: "calendar.badge.clock", title: "自动记账与提醒") {
                    SettingsDisclosure(value: "\(rules.count) 条规则")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var privacyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsCard {
                SettingsRow(symbol: "faceid", title: "Face ID 与隐私模糊") {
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
            .font(.caption)
            .foregroundStyle(Color.appTertiaryText)
            .padding(.leading, 4)
        }
    }

    private var dataCard: some View {
        SettingsCard {
            Button {
                exportCSV()
            } label: {
                SettingsRow(symbol: "square.and.arrow.up.fill", title: "CSV 数据导出") {
                    SettingsDisclosure(value: "\(accounts.count) 个账户")
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Button {
                isImporting = true
            } label: {
                SettingsRow(symbol: "square.and.arrow.down.fill", title: "CSV 数据导入") {
                    SettingsDisclosure()
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            SettingsRow(symbol: "icloud.fill", title: "iCloud 同步与备份") {
                Text(sharedStoreConfigured ? "已配置" : "需配置")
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
                SettingsRow(symbol: "chart.line.uptrend.xyaxis", title: "净资产走势") {
                    SettingsDisclosure()
                }
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Button {
                router.push(.allocation)
            } label: {
                SettingsRow(symbol: "chart.pie.fill", title: "资产分配") {
                    SettingsDisclosure()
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
    .environment(ExchangeRateStore())
    .modelContainer(PreviewSeeder.previewContainer())
}
