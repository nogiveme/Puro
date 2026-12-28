import SwiftUI
import SwiftData

struct LiquidAssetsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false

    @State private var section = WalletSection.debit
    @State private var viewportHeight: CGFloat = 0
    @State private var isSearching = false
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

    private var filteredAccounts: [AssetAccount] {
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

    private var list: Bool { preferList || isSearching || voiceOver || typeSize.isAccessibilitySize }

    private var newGroupItem: ((UUID?) -> Void)? {
        guard !isSearching else { return nil }
        return { group in add(group) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                balance
                if isSearching { searchField }
                tabs
                walletContent
            }
            .frame(maxWidth: 580, minHeight: viewportHeight, alignment: .topLeading)
            .padding(.horizontal, Theme.Spacing.screen)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.containerSize.height
        } action: { _, height in
            viewportHeight = height
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .appScreenBackground()
        .navigationTitle("流动资金")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { NavigationBackButton() }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    isSearching.toggle()
                    if !isSearching { searchText = "" }
                } label: { toolIcon(isSearching ? "xmark" : "magnifyingglass") }
                    .accessibilityLabel(isSearching ? "结束搜索" : "搜索账户")
                options
            }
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

    // 只在标签下方识别切换，保留标签栏自身的横向滚动和搜索框选词。
    private var walletContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            let items = filteredAccounts
            if items.isEmpty {
                emptyState
            } else {
                GroupSections(scope: section.scope, accounts: items, onAdd: newGroupItem) { grouped in
                    WalletStack(accounts: grouped, useList: list, hidden: amountsHidden, open: open)
                }
                .frame(maxWidth: .infinity)
            }
            footerButtons
        }
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 20, coordinateSpace: .global)
                .onEnded { value in
                    section = section.afterSwipe(value.translation, predicted: value.predictedEndTranslation)
                }
        )
    }

    private var balance: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("可用余额").appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                AmountText(value: total, style: .hero, hidden: amountsHidden)
            }
            Spacer(minLength: 0)
            Button { amountsHidden.toggle() } label: {
                Image(systemName: amountsHidden ? "eye.slash" : "eye")
                    .appSymbol(.toolbar)
                    .foregroundStyle(Color.appSecondaryText)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(amountsHidden ? "显示金额" : "隐藏金额")
        }
        .padding(.top, 8)
    }

    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(WalletSection.allCases) { tab in
                        let selected = section == tab
                        Button { section = tab } label: {
                            Text(tab.rawValue)
                                .appFont(.sectionTitle)
                                .foregroundStyle(selected ? onAccent : Color.appPrimaryText)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(selected ? accent : Color.appCard, in: Capsule())
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: section) { _, selected in
                proxy.scrollTo(selected)
            }
        }
    }

    private var options: some View {
        Menu {
            Button("更新余额", systemImage: "arrow.triangle.2.circlepath") { router.presentQuickAction(.updateBalance) }
            Button("账户转账", systemImage: "arrow.left.arrow.right") { router.presentQuickAction(.transfer) }
            Divider()
            if section.cardKind != nil {
                Button("手动查找卡面", systemImage: "magnifyingglass") { scan(.catalog) }
            }
            Button("管理分组", systemImage: "folder") { managing = true }
            Toggle("列表显示", isOn: $preferList)
        } label: {
            toolIcon("ellipsis")
        }
        .accessibilityLabel("更多操作")
    }

    private func toolIcon(_ name: String) -> some View {
        Image(systemName: name)
            .appSymbol(.toolbar)
            .foregroundStyle(Color.appPrimaryText)
            .frame(width: 36, height: 36)
            .background(Color.appCard, in: Circle())
    }

    private var emptyState: some View {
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

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.appSecondaryText)
            TextField("搜索\(section.rawValue)或分组", text: $searchText)
                .appFont(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.appTertiaryText)
                }
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(Color.appElevated, in: RoundedRectangle(cornerRadius: 12))
    }

    private var footerButtons: some View {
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

extension WalletSection {
    func afterSwipe(_ translation: CGSize, predicted: CGSize) -> Self {
        let dx = translation.width
        let distance = abs(dx)
        guard distance >= 24, distance > abs(translation.height) * 1.5,
              distance >= 54 || (abs(predicted.width) >= 100 && predicted.width.sign == dx.sign)
        else { return self }

        let sections = Self.allCases
        guard let index = sections.firstIndex(of: self) else { return self }
        let next = index + (dx < 0 ? 1 : -1)
        return sections.indices.contains(next) ? sections[next] : self
    }
}

#Preview {
    NavigationStack { LiquidAssetsView() }
        .environment(AppRouter())
        .modelContainer(PreviewSeeder.previewContainer())
}
