import SwiftUI
import SwiftData

/// 抽屉自行管理开合状态，避免松手时让首页重新汇总账本。
struct AllocationDrawer: ViewModifier {
    @State private var isExpanded: Bool
    private let segments: [CategoryShare]
    @Environment(AppRouter.self) private var router

    init(initiallyExpanded: Bool, shares: [CategoryShare]) {
        _isExpanded = State(initialValue: initiallyExpanded)
        segments = shares.filter { $0.total > 0 }
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: AllocationDrawerLayout.handleHeight)
            }
            .accessibilityHidden(isExpanded)
            .overlay { drawer }
    }

    private var drawer: some View {
        GeometryReader { proxy in
            AllocationSlide(
                isExpanded: $isExpanded,
                layout: AllocationDrawerLayout(availableHeight: proxy.size.height),
                handle: handle,
                chart: AllocationView(
                    embedded: true,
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
                .appFont(14, weight: .medium)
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
        .frame(height: AllocationDrawerLayout.handleHeight)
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
    @GestureState private var dragProgress: CGFloat? = nil

    var body: some View {
        let progress = dragProgress ?? (isExpanded ? 1 : 0)
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.24 * Double(progress))
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(isExpanded)
                .onTapGesture { isExpanded = false }
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                handle
                    .gesture(drag)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(isExpanded ? "收起资产分配" : "展开资产分配")
                    .accessibilityAction { isExpanded.toggle() }

                chart
                    .accessibilityHidden(!isExpanded)
                    .allowsHitTesting(isExpanded)
            }
            .frame(height: layout.height)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                    .fill(Color.appCard)
                    .shadow(color: .black.opacity(0.08), radius: 14, y: -2)
            )
            .offset(y: layout.offset(progress: progress))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .clipped()
            // 固定视口在安全区底部裁掉移出的图表，只延伸卡片底色到屏幕边缘。
            .background(alignment: .bottom) {
                Color.clear.frame(height: 1)
                    .background(Color.appCard, ignoresSafeAreaEdges: .bottom)
            }
        }
        .animation(dragProgress == nil && !reduceMotion ? .snappy(duration: 0.28) : nil, value: progress)
        .accessibilityAction(.escape) { isExpanded = false }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($dragProgress) { value, state, transaction in
                transaction.disablesAnimations = true
                state = layout.progress(expanded: isExpanded, translation: value.translation.height)
            }
            .onEnded { value in
                isExpanded = layout.shouldExpand(
                    expanded: isExpanded,
                    translation: value.translation,
                    predictedY: value.predictedEndTranslation.height
                )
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
