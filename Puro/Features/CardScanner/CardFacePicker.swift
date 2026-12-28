import SwiftUI

/// New accounts can use the catalog without starting a camera session.
struct CardFacePicker: View {
    let kind: CardKind
    let artworkID: String?
    let choose: (CardSelection) -> Void
    let remove: () -> Void
    @State private var showing = false

    var body: some View {
        HStack(spacing: 12) {
            Button { showing = true } label: {
                HStack(spacing: 10) {
                    if let artworkID {
                        CatalogCardImage(artworkID: artworkID, thumbnail: true)
                            .frame(width: 80, height: 52)
                            .clipped()
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "creditcard").appSymbol(.toolbar)
                    }
                    Text(artworkID == nil ? "选择卡面" : "更换卡面").appFont(.sectionTitle)
                    Spacer(minLength: 0)
                    SettingsDisclosure(value: artworkID == nil ? "选填" : nil)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if artworkID != nil {
                Button("移除", role: .destructive, action: remove)
                    .appFont(.subheadline)
                    .frame(minHeight: 44)
                    .accessibilityLabel("移除卡面")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .appCardStyle(radius: 16)
        .sheet(isPresented: $showing) {
            CardCatalogView(issuer: "", kind: kind, choose: { selection in
                guard selection.category == (kind == .credit ? .liability : .liquid) else { return }
                choose(selection)
                showing = false
            }, camera: nil, skip: {
                remove()
                showing = false
            }, close: { showing = false })
        }
    }
}
