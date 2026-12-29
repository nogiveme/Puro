import SwiftUI

struct AllocationPages: View {
    let shares: [CategoryShare]
    let open: (Route) -> Void
    @State private var selection: Int? = 0
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            DrawerPicker(titles: ["总资产", "资产 K 线"], selected: selection ?? 0, progress: progress) { index in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { selection = index }
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.top, 8)

            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    AllocationView(embedded: true, overviewShares: shares, onOpenCategory: open)
                        .containerRelativeFrame(.horizontal)
                        .id(0)
                    NetWorthHistory(shares: shares)
                        .containerRelativeFrame(.horizontal)
                        .id(1)
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $selection, anchor: .center)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                CategoryPaging.progress(offset: geometry.contentOffset.x + geometry.contentInsets.leading,
                                        width: geometry.containerSize.width, count: 2)
            } action: { _, value in progress = value }
        }
    }
}

struct DrawerPicker: View {
    let titles: [String]
    let selected: Int
    let progress: CGFloat
    let select: (Int) -> Void

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { i in
                Button { select(i) } label: {
                    Text(titles[i]).appFont(.sectionTitle)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected == i ? .isSelected : [])
            }
        }
    }

    var body: some View {
        labels.foregroundStyle(Color.appPrimaryText)
            .background(Color.appBackground, in: Capsule())
            .overlay {
                labels.foregroundStyle(Color.appCard)
                    .background(Color.appPrimaryText)
                    .mask {
                        GeometryReader { proxy in
                            let width = proxy.size.width / CGFloat(titles.count)
                            Capsule().frame(width: width).offset(x: width * progress)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}
