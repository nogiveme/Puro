import SwiftUI

private extension CardArtChoice {
    var subtitle: String {
        [CardIssuer.normalized(issuer), isCredit ? "信用卡" : "借记卡", organization, tier]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct CardReviewView: View {
    let candidates: [CardCandidate]
    let choose: (CardSelection) -> Void
    let rescan: () -> Void
    let manual: () -> Void
    let reject: () -> Void
    let close: () -> Void

    @State private var artwork: String?
    @State private var product: CardSelection?
    @Environment(\.appAccent) private var accent

    private var current: CardCandidate? {
        candidates.first { $0.id == artwork } ?? candidates.first
    }

    private var confirmed: CardSelection? {
        guard let current else { return nil }
        if current.products.count == 1, let only = current.products.first { return CardSelection(only) }
        return product
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("哪一张是你的卡？").appFont(24, weight: .bold)
                    Text("找到了 \(candidates.count) 张相似卡面，请核对颜色和版次。")
                        .appFont(14).foregroundStyle(Color.appSecondaryText)
                        .padding(.bottom, 8)
                    ForEach(candidates) { candidate in
                        if let first = candidate.products.first {
                            let shared = candidate.products.count > 1
                            CardChoiceRow(artworkID: candidate.id,
                                          title: shared ? "同一卡面 · \(candidate.products.count) 款产品" : first.name,
                                          caption: shared ? "请核对发卡行和产品" : first.subtitle,
                                          selected: current?.id == candidate.id) {
                                if current?.id != candidate.id {
                                    product = nil
                                    artwork = candidate.id
                                }
                            }
                        }
                    }
                    if let current, current.products.count > 1 {
                        Text("核对发卡行与卡产品").appFont(17, weight: .semibold).padding(.top, 8)
                        ForEach(current.products) { choice in
                            let selection = CardSelection(choice)
                            CardChoiceRow(artworkID: nil, title: choice.name, caption: choice.subtitle,
                                          selected: product == selection) { product = selection }
                        }
                        if let cover = current.coverOnly ?? current.cover(afterChecking: product) {
                            CardChoiceRow(artworkID: nil, title: "只用卡面", caption: "\(cover.name) · 暂不指定具体产品",
                                          selected: product == cover) { product = cover }
                        }
                    }
                    HStack {
                        Button("都不符合", action: reject)
                        Spacer()
                        Button("手动查找", action: manual)
                    }
                    .appFont(15)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 8)
                }
                .frame(maxWidth: 580)
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) {
                    WalletAction(title: "重拍", primary: false, action: rescan)
                    WalletAction(title: "使用此卡面") {
                        if let confirmed { choose(confirmed) }
                    }
                    .disabled(confirmed == nil)
                    .opacity(confirmed == nil ? 0.45 : 1)
                }
                .padding(20)
                .background(Color.appBackground)
            }
            .appScreenBackground()
            .navigationTitle("核对卡面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: close) }
            }
        }
        .foregroundStyle(Color.appPrimaryText)
        .tint(accent)
    }
}

struct CardCatalogView: View {
    let issuer: String
    let choose: (CardSelection) -> Void
    let camera: () -> Void
    let skip: () -> Void
    let close: () -> Void

    @Environment(\.appAccent) private var accent
    @State private var query = ""
    @State private var results: [CardArtChoice] = []
    @State private var error: String?
    @State private var busy = true
    @State private var retry: UUID?
    @State private var managingLibrary = false
    @State private var limit = 40
    @State private var more = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    HStack {
                        CardLibraryButton(onPresentationChange: { managingLibrary = $0 })
                        Spacer()
                        Button("暂不添加卡面", action: skip)
                    }
                    .appFont(14).frame(minHeight: 44)
                    if busy && results.isEmpty {
                        ProgressView().padding()
                    } else if let error {
                        Text(error).foregroundStyle(Color.appSecondaryText)
                            .multilineTextAlignment(.center)
                        Button("重试") { retry = UUID() }
                    } else if results.isEmpty {
                        ContentUnavailableView("没有匹配的卡面", systemImage: "magnifyingglass",
                                               description: Text("试试银行名称或更短的产品关键词。"))
                    }
                    // Suspend image tasks while the sheet is open, especially after clearing the cache.
                    ForEach(managingLibrary ? [] : results) { result in
                        CardChoiceRow(artworkID: result.artworkID, title: result.name,
                                      caption: result.subtitle, selected: nil) {
                            choose(CardSelection(result))
                        }
                    }
                    if more {
                        Button(busy ? "加载中…" : "加载更多") { limit += 40 }
                            .disabled(busy)
                            .frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: 580)
                .padding(.horizontal, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .appScreenBackground()
            .navigationTitle("手动查找")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: close) }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: camera) { Image(systemName: "camera") }.accessibilityLabel("拍摄银行卡")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "银行、卡产品或卡组织")
            .onAppear { if query.isEmpty { query = issuer } }
            .onChange(of: query) { resetSearch() }
            .onChange(of: WalletArtworkCache.shared.revision) { resetSearch() }
            .task(id: managingLibrary ? nil : SearchRequest(query: query, revision: WalletArtworkCache.shared.revision,
                                                             retry: retry, limit: limit)) {
                if !managingLibrary { await search() }
            }
        }
        .tint(accent)
    }

    private struct SearchRequest: Equatable {
        let query: String
        let revision: Int
        let retry: UUID?
        let limit: Int
    }

    private func resetSearch() {
        results = []
        retry = nil
        limit = 40
        more = false
    }

    private func search() async {
        busy = true
        error = nil
        do {
            try await Task.sleep(for: .milliseconds(180))
            if retry != nil { try await CardScanModel.retryMissingCatalog() }
            let matches = try await CardArtStore.shared.search(query, limit: limit + 1)
            try Task.checkCancellation()
            results = Array(matches.prefix(limit))
            more = matches.count > limit
        } catch {
            guard !Task.isCancelled else { return }
            more = false
            self.error = error.localizedDescription
        }
        busy = false
    }
}

private struct CardChoiceRow: View {
    let artworkID: String?
    let title: String
    let caption: String
    let selected: Bool?
    let action: () -> Void

    @Environment(\.appAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if let artworkID {
                    CatalogCardImage(artworkID: artworkID, thumbnail: true)
                        .frame(width: 102, height: 72)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).appFont(15, weight: .semibold).foregroundStyle(Color.appPrimaryText)
                    Text(caption).appFont(12).foregroundStyle(Color.appSecondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let selected {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(accent)
                } else {
                    Image(systemName: "chevron.right").foregroundStyle(Color.appTertiaryText)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                if selected == true {
                    RoundedRectangle(cornerRadius: 16).stroke(accent, lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == true ? .isSelected : [])
    }
}
