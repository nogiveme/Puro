import SwiftUI

/// 首页底部抽屉：从屏幕底边伸出的整宽面板，提示上滑查看资产分配。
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
        VStack(spacing: 8) {
            Capsule()
                .fill(Color.appTertiaryText.opacity(0.5))
                .frame(width: 36, height: 4)
                .padding(.top, 2)

            Text("上滑查看资产分配")
                .font(.system(size: 12))
                .foregroundStyle(Color.appSecondaryText)

            GeometryReader { proxy in
                let total = max(segments.reduce(0) { $0 + max($1.value, 0) }, 1)
                let gap: CGFloat = 2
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
            .frame(height: 8)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 22,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 22,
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
        .accessibilityLabel("上滑查看资产分配")
        .accessibilityAction { onOpen() }
    }
}
