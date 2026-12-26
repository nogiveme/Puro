import SwiftUI
import SwiftData

/// 抓手和图表共用同一个位移，拖动只改变位置，不改变矩形图的布局尺寸。
struct AllocationDrawer: View {
    struct Segment: Identifiable {
        let id: String
        let color: Color
        let value: Double
    }

    static let handleHeight: CGFloat = 80
    @Binding var isExpanded: Bool
    let segments: [Segment]
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState(resetTransaction: Transaction(animation: .snappy(duration: 0.28)))
    private var translation: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height - 24, Self.handleHeight)
            let travel = max(height - Self.handleHeight, 1)
            let offset = min(travel, max(0, (isExpanded ? 0 : travel) + translation))
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.24 * Double(1 - offset / travel))
                    .ignoresSafeArea(.container, edges: .top)
                    .allowsHitTesting(isExpanded)
                    .onTapGesture { settle(false) }
                    .accessibilityHidden(true)

                VStack(spacing: 0) {
                    handle
                        .gesture(drag(travel: travel))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(isExpanded ? "收起资产分配" : "展开资产分配")
                        .accessibilityAction { settle(!isExpanded) }

                    AllocationView(
                        embedded: true,
                        onOpenCategory: { category in
                            isExpanded = false
                            router.push(.category(category))
                        },
                        onOpenHolding: { id in
                            isExpanded = false
                            router.push(.investmentDetail(id))
                        }
                    )
                    .accessibilityHidden(!isExpanded)
                    .allowsHitTesting(isExpanded)
                }
                .frame(height: height)
                // 只裁剪内容，保持图表尺寸不变，让抽屉背景一直延伸到屏幕底边。
                .frame(height: height - offset, alignment: .top)
                .clipped()
                .background(
                    UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                        .fill(Color.appCard)
                        .shadow(color: .black.opacity(0.08), radius: 14, y: -2)
                        .ignoresSafeArea(.container, edges: .bottom)
                )
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .accessibilityAction(.escape) { settle(false) }
    }

    private var handle: some View {
        VStack(spacing: 9) {
            Capsule().fill(Color.appTertiaryText.opacity(0.6)).frame(width: 36, height: 4)
            Text("资产分配")
                .appFont(14, weight: .medium)
                .foregroundStyle(Color.appSecondaryText)
            if !segments.isEmpty {
                GeometryReader { proxy in
                    let total = segments.reduce(0) { $0 + $1.value }
                    let width = max(0, proxy.size.width - CGFloat(segments.count - 1) * 2)
                    HStack(spacing: 2) {
                        ForEach(segments) { segment in
                            Rectangle()
                                .fill(segment.color)
                                .frame(width: width * CGFloat(segment.value / total))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 6)
            }
        }
        .padding(.horizontal, Theme.Spacing.screen)
        .frame(maxWidth: .infinity)
        .frame(height: Self.handleHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }

    private func drag(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($translation) { value, state, transaction in
                transaction.animation = nil
                state = value.translation.height
            }
            .onEnded { value in
                if abs(value.translation.height) < 6 && abs(value.translation.width) < 6 {
                    settle(!isExpanded)
                } else {
                    let projected = (isExpanded ? 0 : travel) + value.predictedEndTranslation.height
                    settle(projected < travel / 2)
                }
            }
    }

    private func settle(_ expanded: Bool) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
            isExpanded = expanded
        }
    }
}

#Preview("资产分配 · 空账本") {
    @Previewable @State var expanded = false
    AllocationDrawer(isExpanded: $expanded, segments: [])
        .appScreenBackground()
        .environment(AppRouter())
        .modelContainer(for: AssetAccount.self, inMemory: true)
}
