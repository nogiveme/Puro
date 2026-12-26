import SwiftUI

private struct WalletFace: Identifiable {
    let account: AssetAccount
    let template: WalletTemplateKind?
    let art: WalletArtworkCache.Art?
    var id: UUID { account.id }
    var aspect: CGFloat { art?.aspect ?? 350 / 221 }
    var caption: String {
        guard let product = art?.products.first(where: { $0.productID == account.productID }),
              !product.organization.isEmpty,
              !account.name.localizedCaseInsensitiveContains(product.organization) else { return account.name }
        return account.name + " · " + product.organization
    }
}

struct WalletStack: View {
    let accounts: [AssetAccount]
    let useList: Bool
    let hidden: Bool
    let open: (AssetAccount) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activeID: UUID?
    @State private var images: [String: WalletArtworkCache.Art] = [:]

    private struct LoadKey: Equatable {
        let artworkIDs: Set<String>
        let revision: Int
    }

    private var key: LoadKey {
        let ids = accounts.compactMap { CardAccountRules.supportsArtwork($0) ? $0.artworkID : nil }
        return LoadKey(artworkIDs: useList ? [] : Set(ids), revision: WalletArtworkCache.shared.revision)
    }

    private func face(_ account: AssetAccount) -> WalletFace? {
        guard !useList else { return nil }
        if WalletSection.virtual.contains(account), let template = WalletTemplateKind(institution: account.institution) {
            return WalletFace(account: account, template: template, art: nil)
        }
        guard CardAccountRules.supportsArtwork(account), let id = account.artworkID, let art = images[id] else {
            return nil
        }
        return WalletFace(account: account, template: nil, art: art)
    }

    var body: some View {
        let faces = accounts.compactMap { face($0) }
        let visibleIDs = Set(faces.map(\.id))
        let rows = accounts.filter { !visibleIDs.contains($0.id) }
        let cards = faces.filter { $0.id != activeID } + faces.filter { $0.id == activeID }
        VStack(spacing: 16) {
            if let front = cards.last {
                deck(cards, front: front)
                summary(front)
            }
            if !rows.isEmpty {
                SettingsCard {
                    ForEach(rows) { account in
                        row(account)
                        if account.id != rows.last?.id { SettingsDivider() }
                    }
                }
            }
        }
        .task(id: key) {
            let request = key
            var loaded: [String: WalletArtworkCache.Art] = [:]
            for id in request.artworkIDs {
                guard !Task.isCancelled else { return }
                loaded[id] = try? await WalletArtworkCache.shared.load(id)
            }
            if !Task.isCancelled && request == key { images = loaded }
        }
    }

    private func deck(_ cards: [WalletFace], front: WalletFace) -> some View {
        let exposure = CGFloat(0.24 / 1.586)
        let height = CGFloat(cards.count - 1) * exposure + min(1 / front.aspect, 1.2)
        return Color.clear
            .aspectRatio(1 / height, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, item in
                        let focused = item.id == front.id
                        let cardHeight = width * min(1 / item.aspect, 1.2)
                        Button {
                            if focused { open(item.account) }
                            else {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { activeID = item.id }
                            }
                        } label: {
                            faceImage(item)
                                .frame(width: cardHeight * item.aspect, height: cardHeight)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay { RoundedRectangle(cornerRadius: 12).stroke(.black.opacity(0.08)) }
                                .shadow(color: .black.opacity(0.18), radius: focused ? 6 : 2, y: focused ? 5 : 0)
                                .mask(alignment: .top) {
                                    Rectangle()
                                        .frame(width: width + 24, height: focused ? cardHeight + 24 : width * exposure + 12)
                                        .offset(y: -12)
                                }
                                .frame(width: width, height: focused ? cardHeight : width * exposure, alignment: .top)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(y: CGFloat(index) * width * exposure)
                        .zIndex(Double(index))
                        .accessibilityLabel(item.account.name)
                        .accessibilityHint(focused ? "查看卡片详情" : "展开卡片")
                    }
                }
            }
            .frame(maxWidth: 448)
    }

    @ViewBuilder private func faceImage(_ face: WalletFace) -> some View {
        if let art = face.art {
            Image(decorative: art.image, scale: 1).resizable().scaledToFit()
        } else if let template = face.template {
            VirtualWalletCard(kind: template)
        }
    }

    private func summary(_ card: WalletFace) -> some View {
        let title = card.template?.title ?? CardAccountRules.issuer(of: card.account)
        return Button { open(card.account) } label: {
            HStack(spacing: 8) {
                ValueRow(label: labels(title, card.caption), value: amount(card.account))
                chevron
            }
            .padding(16)
            .appCardStyle(radius: 16)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 448)
    }

    private func row(_ account: AssetAccount) -> some View {
        Button { open(account) } label: {
            HStack(spacing: 10) {
                if account.category == .liability {
                    InstitutionIcon(name: CardAccountRules.issuer(of: account), symbolName: "creditcard",
                                    color: Color.appSecondaryText)
                } else {
                    InstitutionIcon(account: account)
                }
                ValueRow(label: labels(account.name, CardAccountRules.issuer(of: account)), value: amount(account))
                chevron
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(Color.appSecondaryText)
    }

    private func labels(_ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).appFont(16, weight: .semibold).foregroundStyle(Color.appPrimaryText)
            if !caption.isEmpty && caption != title {
                Text(caption).appFont(13).foregroundStyle(Color.appSecondaryText)
            }
        }
    }

    private func amount(_ account: AssetAccount) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if account.category == .liability {
                Text("待还").appFont(12).foregroundStyle(Color.appSecondaryText)
            }
            AmountText(value: account.balance, size: 18, weight: .semibold, hidden: hidden)
        }
    }
}
