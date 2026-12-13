import SwiftUI

/// 首页底部的资产分配触发条：彩色比例段 + 按住上滑/轻点打开色块图。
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
        VStack(spacing: 9) {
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

            HStack(spacing: 6) {
                Text("资产分配")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)

                Spacer()

                Text("按住上滑查看")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appSecondaryText)

                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.appTertiaryText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            Color.appCard,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .shadow(color: Color.black.opacity(0.06), radius: 12, x: 0, y: 4)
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
        .padding(.horizontal, Theme.Spacing.screen)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(Color.appBackground.opacity(0.94))
    }
}
