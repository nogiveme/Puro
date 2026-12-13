import SwiftUI

/// 首页底部凸起的资产分配触发块：像抽屉把手一样从屏幕底部伸出，
/// 按住上滑（或轻点）打开资产分配色块图。
struct AllocationTriggerBar: View {
    struct Segment: Identifiable {
        let id: String
        let color: Color
        let value: Double
    }

    let segments: [Segment]
    let onOpen: () -> Void

    @State private var dragOffset: CGFloat = 0

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            drawerBlock
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
    }

    private var drawerBlock: some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color.appTertiaryText.opacity(0.55))
                .frame(width: 36, height: 4)

            GeometryReader { proxy in
                let total = max(segments.reduce(0) { $0 + max($1.value, 0) }, 1)
                let gap: CGFloat = 3
                let usable = max(
                    proxy.size.width - gap * CGFloat(max(segments.count - 1, 0)),
                    1
                )
                HStack(spacing: gap) {
                    ForEach(segments) { segment in
                        Capsule()
                            .fill(segment.color)
                            .frame(width: max(usable * CGFloat(max(segment.value, 0) / total), 3))
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 5) {
                Text("资产分配")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)

                Spacer(minLength: 12)

                Text("按住上滑")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)

                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.appTertiaryText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 18)
        .frame(width: 250)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 20,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 20,
                style: .continuous
            )
            .fill(Color.appCard)
            .shadow(color: Color.black.opacity(0.08), radius: 14, x: 0, y: -2)
            .ignoresSafeArea(edges: .bottom)
        )
        .offset(y: dragOffset)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    dragOffset = min(0, value.translation.height)
                }
                .onEnded { value in
                    withAnimation(.easeOut(duration: 0.15)) {
                        dragOffset = 0
                    }
                    let isUpSwipe = value.translation.height < -36
                    let isTap = abs(value.translation.width) < 12
                        && abs(value.translation.height) < 12
                    if isUpSwipe || isTap {
                        onOpen()
                    }
                }
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("资产分配，按住上滑查看")
        .accessibilityAction { onOpen() }
    }
}
