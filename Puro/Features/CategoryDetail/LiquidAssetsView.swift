import SwiftUI
import SwiftData

struct LiquidAssetsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false

    @State private var section = WalletSection.debit
    @State private var viewportHeight: CGFloat = 0
    @State private var searchText = ""
    @State private var preferList = false
    @State private var managing = false
    @State private var editorTarget: AccountEditorTarget?
    @State private var details: AssetAccount?
    @State private var scanner: CardScannerMode?
    @State private var pending: CardSelection?
    @State private var addingWithoutArt = false
    @State private var choosingExisting = false

    private var search: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func filteredAccounts(in section: WalletSection) -> [AssetAccount] {
        accounts.filter { account in
            section.contains(account) && (search.isEmpty ||
                account.name.localizedCaseInsensitiveContains(search) ||
                CardAccountRules.issuer(of: account).localizedCaseInsensitiveContains(search) ||
                account.groupName.localizedCaseInsensitiveContains(search))
        }
    }

    private var total: Double {
        accounts.reduce(0) { sum, account in
            if account.isArchived || account.categoryRaw != AssetCategory.liquid.rawValue { return sum }
            return sum + account.balance
        }
    }

    private var requiresList: Bool { voiceOver || typeSize.isAccessibilitySize }

    private var newGroupItem: ((UUID?) -> Void)? {
        guard search.isEmpty else { return nil }
        return { group in add(group) }
    }

    var body: some View {
        let artworkIDs = Set(accounts.filter { CardAccountRules.supportsArtwork($0) }.compactMap(\.artworkID))
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                balance
                AssetSearchField(prompt: "搜索\(section.rawValue)或分组", text: $searchText)
                CategoryPager(items: WalletSection.allCases, selection: $section,
                              accessory: { displayModeButton }, title: { $0.rawValue }) { page in
                    walletContent(page)
                }
            }
            .frame(maxWidth: 580, minHeight: viewportHeight, alignment: .topLeading)
            .padding(.horizontal, Theme.Spacing.screen)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.containerSize.height
        } action: { _, height in
            viewportHeight = height
        }
        .task(id: artworkIDs) {
            await CardArtStore.shared.prioritizeWalletImages(artworkIDs)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .appScreenBackground()
        .navigationTitle("流动资金")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { options }
        }
        .sheet(item: $editorTarget) { target in
            AccountEditorView(category: target.category, account: target.account,
                              initialGroupID: target.initialGroupID, cardSelection: target.cardSelection,
                              newCreditCard: target.category == .liability && target.account == nil,
                              walletSection: section)
                .presentationDetents([.large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
        .sheet(item: $details) { account in
            CardArtworkEditor(account: account, showDetails: true)
        }
        .sheet(isPresented: $managing) { GroupsView(scope: section.scope) }
        .fullScreenCover(item: $scanner, onDismiss: scannerClosed) { mode in
            if let kind = section.cardKind {
                CardScannerView(kind: kind, initialMode: mode, onSkip: { addingWithoutArt = true }) { result in
                    pending = result
                }
            }
        }
        .confirmationDialog("已有相同卡面的明细", isPresented: $choosingExisting, titleVisibility: .visible) {
            Button("新增另一张") { newCard() }
            ForEach(existing) { account in
                Button("查看 · \(account.name)") {
                    pending = nil
                    open(account)
                }
            }
            Button("取消", role: .cancel) { pending = nil }
        } message: {
            Text("相同图案可以对应多张卡。请选择已有明细，或新增另一张。")
        }
    }

    private func walletContent(_ section: WalletSection) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            let items = filteredAccounts(in: section)
            if items.isEmpty {
                emptyState(section)
            } else {
                GroupSections(scope: section.scope, accounts: items, onAdd: newGroupItem) { grouped in
                    WalletStack(accounts: grouped, useList: preferList || requiresList, hidden: amountsHidden, open: open)
                }
                .frame(maxWidth: .infinity)
            }
            footerButtons(section)
        }
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var balance: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("可用余额").appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
            AmountText(value: total, style: .hero, hidden: amountsHidden)
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var displayModeButton: some View {
        if !requiresList {
            Button { preferList.toggle() } label: {
                Image(systemName: preferList ? "creditcard" : "list.bullet")
                    .appSymbol(.action)
                    .foregroundStyle(Color.appPrimaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(preferList ? "切换为卡片显示" : "切换为列表显示")
        }
    }

    private var options: some View {
        Menu {
            Button("更新余额", systemImage: "arrow.triangle.2.circlepath") { router.presentQuickAction(.updateBalance) }
            Button("账户转账", systemImage: "arrow.left.arrow.right") { router.presentQuickAction(.transfer) }
            Divider()
            if section.cardKind != nil {
                Button("选择卡面", systemImage: "magnifyingglass") { scan(.catalog) }
            }
            Button("管理分组", systemImage: "folder") { managing = true }
        } label: {
            Image(systemName: "ellipsis").frame(width: 34, height: 34)
        }
        .accessibilityLabel("更多操作")
    }

    private func emptyState(_ section: WalletSection) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "wallet.pass")
                .appSymbol(.feature)
                .foregroundStyle(Color.appTertiaryText)
            Text(search.isEmpty ? "暂无\(section.rawValue)" : "没有匹配的明细")
                .appFont(.sectionTitle)
            if section == .credit {
                Text("信用卡待还金额计入负债，已从可用余额中排除。").appFont(.footnote)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(Color.appSecondaryText)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .appCardStyle(radius: 16)
    }

    private func footerButtons(_ section: WalletSection) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if let kind = section.cardKind {
                WalletAction(title: "拍摄\(kind.rawValue)", symbol: "camera") { scan(.camera) }
                WalletAction(title: "手动新增", symbol: "plus", primary: false) { add(nil) }
            } else {
                WalletAction(title: "添加电子钱包", symbol: "plus") { add(nil) }
            }
        }
    }

    private func add(_ group: UUID?) {
        editorTarget = AccountEditorTarget(category: section == .credit ? .liability : .liquid, account: nil,
                                           initialGroupID: group)
    }

    private func scan(_ mode: CardScannerMode) {
        guard section.cardKind != nil else { return }
        pending = nil
        addingWithoutArt = false
        scanner = mode
    }

    private func open(_ account: AssetAccount) {
        if CardAccountRules.supportsArtwork(account) || WalletSection.virtual.contains(account) {
            details = account
        } else {
            editorTarget = AccountEditorTarget(category: account.category, account: account)
        }
    }

    private var existing: [AssetAccount] {
        guard let pending else { return [] }
        return accounts.filter {
            CardAccountRules.supportsArtwork($0) && $0.category == pending.category &&
                $0.artworkID == pending.artworkID &&
                CardIssuer.normalized(CardAccountRules.issuer(of: $0)) == pending.issuer
        }
    }

    private func scannerClosed() {
        if addingWithoutArt {
            addingWithoutArt = false
            add(nil)
        } else if let pending {
            if existing.isEmpty { newCard() }
            else { choosingExisting = true }
        }
    }

    private func newCard() {
        guard let pending else { return }
        editorTarget = AccountEditorTarget(category: pending.category, account: nil, cardSelection: pending)
        self.pending = nil
    }
}

#Preview {
    NavigationStack { LiquidAssetsView() }
        .environment(AppRouter())
        .modelContainer(PreviewSeeder.previewContainer())
}
