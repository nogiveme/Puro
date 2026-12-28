import SwiftUI
import SwiftData

/// 抽屉自行管理开合状态，避免松手时让首页重新汇总账本。
struct AllocationDrawer: ViewModifier {
    @State private var isExpanded: Bool
    @ScaledMetric(relativeTo: .subheadline) private var labelHeight: CGFloat = 20
    private var handleHeight: CGFloat {
        AllocationDrawerLayout.handleHeight + max(0, labelHeight - 20)
    }

    private let segments: [CategoryShare]
    @Environment(AppRouter.self) private var router

    init(initiallyExpanded: Bool, shares: [CategoryShare]) {
        _isExpanded = State(initialValue: initiallyExpanded)
        segments = shares.filter { $0.total > 0 }
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: handleHeight)
            }
            .accessibilityHidden(isExpanded)
            .overlay { drawer }
    }

    private var drawer: some View {
        GeometryReader { proxy in
            AllocationSlide(
                isExpanded: $isExpanded,
                layout: AllocationDrawerLayout(availableHeight: proxy.size.height, handleHeight: handleHeight),
                handle: handle,
                chart: AllocationView(
                    embedded: true, overviewShares: segments,
                    onOpenCategory: { category in
                        isExpanded = false
                        router.push(category)
                    },
                    onOpenHolding: { id in
                        isExpanded = false
                        router.push(.investmentDetail(id))
                    }
                )
            )
        }
    }

    private var handle: some View {
        VStack(spacing: 9) {
            Capsule().fill(Color.appTertiaryText.opacity(0.6)).frame(width: 36, height: 4)
            Text("资产分配")
                .appFont(.sectionTitle)
                .foregroundStyle(Color.appSecondaryText)
            if !segments.isEmpty {
                GeometryReader { proxy in
                    let total = segments.reduce(0) { $0 + $1.total }
                    let width = max(0, proxy.size.width - CGFloat(segments.count - 1) * 2)
                    HStack(spacing: 2) {
                        ForEach(segments) { segment in
                            Rectangle()
                                .fill(segment.colors.stripe)
                                .frame(width: width * CGFloat(segment.total / total))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 6)
            }
        }
        .padding(.horizontal, Theme.Spacing.screen)
        .frame(maxWidth: .infinity)
        .frame(height: handleHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }
}

/// 把高频手势状态留在这一层，拖动时复用上层传入的抓手和图表。
private struct AllocationSlide<Handle: View>: View {
    @Binding var isExpanded: Bool
    let layout: AllocationDrawerLayout
    let handle: Handle
    let chart: AllocationView

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touching = false
    @State private var tracking: AllocationDrawerLayout.Drag?
    @State private var snap: AllocationDrawerLayout.Snap?

    var body: some View {
        panel(at: tracking?.position ?? layout.target(expanded: isExpanded))
            .onChange(of: touching) { _, active in
                if !active, let tracking {
                    settle(expanded: isExpanded, from: tracking.position)
                }
            }
            .onChange(of: layout.travel) { _, _ in
                tracking = nil
                snap = nil
            }
    }

    private func panel(at position: CGFloat) -> some View {
        let progress = layout.progress(at: position)
        return ZStack(alignment: .bottom) {
            Color.black.opacity(0.24 * Double(progress))
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(isExpanded)
                .onTapGesture { settle(expanded: false, from: position) }
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                handle
                    .gesture(drag(from: position))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(isExpanded ? "收起资产分配" : "展开资产分配")
                    .accessibilityAction { settle(expanded: !isExpanded, from: position) }

                chart
                    .accessibilityHidden(!isExpanded)
                    .allowsHitTesting(isExpanded)
            }
            .frame(height: layout.height)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                    .fill(Color.appCard)
                    .padding(.bottom, -AllocationDrawerLayout.overscrollLimit)
                    .shadow(color: .black.opacity(0.08), radius: 14, y: -2)
            )
            .offset(y: layout.offset(position))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .clipped()
            // 固定视口在安全区底部裁掉移出的图表，只延伸卡片底色到屏幕边缘。
            .background(alignment: .bottom) {
                Color.clear.frame(height: 1)
                    .background(Color.appCard, ignoresSafeAreaEdges: .bottom)
            }
        }
        .accessibilityAction(.escape) { settle(expanded: false, from: position) }
    }

    private func drag(from position: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($touching) { _, active, _ in active = true }
            .onChanged { value in
                // Sample the spring only when taking over an unfinished animation.
                let origin = snap.flatMap { motion in
                    motion.to == position ? motion.position(at: Date.timeIntervalSinceReferenceDate) : nil
                } ?? position
                var drag = tracking ?? AllocationDrawerLayout.Drag(origin: origin)
                drag.update(value.translation)
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    if snap != nil { snap = nil }
                    tracking = drag
                }
            }
            .onEnded { value in
                guard var drag = tracking else { return }
                drag.update(value.translation)
                let expanded = drag.shouldExpand(
                    expanded: isExpanded,
                    predictedY: value.predictedEndTranslation.height,
                    travel: layout.travel
                )
                settle(
                    expanded: expanded, from: drag.position,
                    velocity: drag.isTap ? 0 : value.velocity.height
                )
            }
    }

    private func settle(expanded: Bool, from position: CGFloat, velocity: CGFloat = 0) {
        let from = layout.offset(position)
        let target = layout.target(expanded: expanded)
        // A fast release near the edge must not fling the panel past its backing.
        let limit = abs(target - from) * 12
        let motion = AllocationDrawerLayout.Snap(
            from: from, to: target, velocity: min(limit, max(-limit, velocity)),
            start: Date.timeIntervalSinceReferenceDate
        )
        snap = reduceMotion ? nil : motion
        withAnimation(reduceMotion ? nil : motion.animation) {
            tracking = nil
            if isExpanded != expanded { isExpanded = expanded }
        }
    }
}

#Preview("资产分配 · 空账本") {
    Color.clear
        .modifier(AllocationDrawer(initiallyExpanded: false, shares: []))
        .appScreenBackground()
        .environment(AppRouter())
        .modelContainer(for: [AssetAccount.self, CustomAssetCategory.self], inMemory: true)
}
