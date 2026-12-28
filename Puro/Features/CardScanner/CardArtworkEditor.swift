import SwiftData
import SwiftUI

/// Can be opened directly from the wallet or as an independent artwork edit
/// from a financial form. Scanning produces a draft, never a ledger mutation.
struct CardArtworkEditor: View {
    let account: AssetAccount
    let showDetails: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @State private var version: CardArtworkVersion
    @State private var selected: CardSelection?
    @State private var product: CardArtChoice?
    @State private var scanner: CardScannerMode?
    @State private var confirmRemove = false
    @State private var editingAccount = false
    @State private var error: String?

    init(account: AssetAccount, showDetails: Bool = false) {
        self.account = account
        self.showDetails = showDetails
        _version = State(initialValue: CardArtworkVersion(account: account))
    }

    private var isCredit: Bool { account.category == .liability }
    private var card: Bool { CardAccountRules.supportsArtwork(account) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let selected {
                        Text("新卡面").appFont(.sectionTitle)
                        CardArtworkPreview(artworkID: selected.artworkID, institution: selected.issuer)
                        Text(selected.name).appFont(.subheadline)
                        Text(version.artworkID == nil ? "当前未设置卡面" : "原卡面")
                            .appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                    }
                    CardArtworkPreview(artworkID: card ? version.artworkID : nil, institution: version.issuer)
                    if showDetails && selected == nil { details }
                    else {
                        Text("\(version.issuer) · \(account.name)")
                            .appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                    }
                    if card { artworkOptions }
                }
                .frame(maxWidth: 520)
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) {
                if selected != nil {
                    WalletAction(title: "确认使用新卡面") { save(selected) }.padding(20)
                } else if showDetails && !isCredit {
                    WalletAction(title: "更新余额") { editingAccount = true }.padding(20)
                }
            }
            .appScreenBackground()
            .navigationTitle(showDetails ? "卡片详情" : "银行卡面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(selected == nil ? "关闭" : "取消") { dismiss() }
                }
                if showDetails && selected == nil {
                    ToolbarItem(placement: .primaryAction) { Button("编辑") { editingAccount = true } }
                }
            }
            .task(id: WalletArtworkCache.shared.revision) {
                product = nil
                guard card, let id = version.artworkID, let productID = version.productID else { return }
                let choices = try? await CardArtStore.shared.products(for: id)
                if !Task.isCancelled { product = choices?.first { $0.productID == productID } }
            }
            .sheet(isPresented: $editingAccount, onDismiss: { dismiss() }) {
                AccountEditorView(category: account.category, account: account)
            }
            .fullScreenCover(item: $scanner) { mode in
                CardScannerView(expectedIssuer: version.issuer, kind: isCredit ? .credit : .debit,
                                initialMode: mode) { selected = $0 }
            }
            .confirmationDialog("确认移除卡面？", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("移除卡面", role: .destructive) { save(nil) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将保留原有明细、余额、历史和付款绑定。")
            }
            .alert("没有更改卡面", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("知道了", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
        .tint(accent)
    }

    @ViewBuilder private var details: some View {
        VStack(spacing: 8) {
            let type = isCredit ? "信用卡 · 待还" : "借记卡"
            Text(card ? "\(version.issuer) · \(type)" : account.name)
                .appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
            AmountText(value: account.balance, style: .hero, hidden: hidden)
        }
        .padding(.vertical, 6)
        SettingsCard {
            if card {
                detailRow("发卡行", version.issuer)
                Divider()
                if let product {
                    detailRow("卡产品", product.name)
                    Divider()
                }
                detailRow(isCredit ? "事由" : "账户名称", account.name)
                Divider()
            }
            detailRow("分组", account.groupName.isEmpty ? "未分组" : account.groupName)
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        ValueRow(label: Text(label), value: Text(value).foregroundStyle(Color.appSecondaryText))
            .appFont(.body)
            .frame(minHeight: 54)
    }

    private var artworkOptions: some View {
        SettingsCard {
            Button { scanner = .camera } label: {
                SettingsRow(symbol: "camera", title: version.artworkID == nil ? "识别卡面" : "重新识别") {
                    SettingsDisclosure()
                }
            }
            SettingsDivider()
            Button { scanner = .catalog } label: {
                SettingsRow(symbol: "magnifyingglass", title: "手动查找") { SettingsDisclosure() }
            }
            if version.artworkID != nil && selected == nil {
                SettingsDivider()
                Button { confirmRemove = true } label: {
                    SettingsRow(symbol: "minus", title: "移除卡面") { SettingsDisclosure() }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func save(_ replacement: CardSelection?) {
        guard !ModelContainerFactory.sharedStoreUnavailable else {
            error = "账本暂时不可用，请稍后再试。"
            return
        }
        do {
            try version.save(replacement, in: context.container)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
