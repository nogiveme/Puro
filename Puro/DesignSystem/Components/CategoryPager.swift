import SwiftUI

enum CategoryPaging {
    static let gap: CGFloat = 6

    static func progress(offset: CGFloat, width: CGFloat, count: Int) -> CGFloat {
        guard width > 0, count > 0 else { return 0 }
        return min(CGFloat(count - 1), max(0, offset / width))
    }

    static func indicator(widths: [CGFloat], progress: CGFloat) -> CGRect {
        guard !widths.isEmpty else { return .zero }
        let p = min(CGFloat(widths.count - 1), max(0, progress))
        let i = Int(p)
        let t = p - CGFloat(i)
        let left = widths.prefix(i).reduce(CGFloat.zero) { $0 + $1 + gap }
        let width = widths[i] + t * (widths[min(i + 1, widths.count - 1)] - widths[i])
        return CGRect(x: left + t * (widths[i] + gap), y: 0, width: width, height: 0)
    }

    static func sliderProgress(widths: [CGFloat], from index: Int, dx: CGFloat) -> CGFloat {
        let x = indicator(widths: widths, progress: CGFloat(index)).midX + dx
        var center = (widths.first ?? 0) / 2
        for i in widths.indices.dropFirst() {
            let step = (widths[i - 1] + widths[i]) / 2 + gap
            if x <= center + step { return CGFloat(i - 1) + max(0, (x - center) / step) }
            center += step
        }
        return CGFloat(max(0, widths.count - 1))
    }
}

private struct CategoryIndicator: Shape {
    let widths: [CGFloat]
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var frame = CategoryPaging.indicator(widths: widths, progress: progress)
        frame.size.height = rect.height
        return Theme.segmentShape.path(in: frame)
    }
}

struct CategoryPager<Item: Hashable & Sendable, Accessory: View, Page: View>: View {
    let items: [Item]
    @Binding var selection: Item
    let titles: [String]
    let pages: [Page]
    let accessory: Accessory
    let spacing: CGFloat

    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var widths: [Int: CGFloat] = [:]
    @State private var width: CGFloat = 0
    @State private var heights: [Item: CGFloat] = [:]
    @State private var scrollProgress: CGFloat?
    @GestureState private var sliderProgress: CGFloat? = nil

    init(items: [Item], selection: Binding<Item>, spacing: CGFloat = 16,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() },
         title: (Item) -> String, @ViewBuilder page: (Item) -> Page) {
        self.items = items
        self._selection = selection
        titles = items.map(title)
        pages = items.map(page)
        self.accessory = accessory()
        self.spacing = spacing
    }

    private var index: Int { items.firstIndex(of: selection) ?? 0 }
    private var progress: CGFloat { sliderProgress ?? scrollProgress ?? CGFloat(index) }
    private var sizes: [CGFloat] { items.indices.map { widths[$0] ?? 0 } }
    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.30) }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        strip.frame(minHeight: 44)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .onChange(of: selection) { _, value in
                        withAnimation(animation) { proxy.scrollTo(value) }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                accessory
            }
            pager
                .padding(.horizontal, -Theme.Spacing.screen)
        }
    }

    private var pager: some View {
        let count = items.count
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(items.indices, id: \.self) { i in
                    pages[i]
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.horizontal, Theme.Spacing.screen)
                        .containerRelativeFrame(.horizontal)
                        // 以自然高度测量各页，避免短页继承最长页面的滚动范围。
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            heights[items[i]] = $0
                        }
                        .accessibilityHidden(i != index)
                        .id(items[i])
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding<Item?>(
            get: { selection },
            set: { if let value = $0 { selection = value } }
        ), anchor: .center)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            CategoryPaging.progress(offset: geometry.contentOffset.x + geometry.contentInsets.leading,
                                    width: geometry.containerSize.width, count: count)
        } action: { _, value in
            scrollProgress = value
        }
        .frame(height: heights[selection], alignment: .top)
    }

    private func label(_ i: Int) -> some View {
        Text(titles[i]).appFont(.sectionTitle).fixedSize()
            .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var strip: some View {
        let gap = CategoryPaging.gap
        let fits = sizes.reduce(0, +) + gap * CGFloat(items.count - 1) <= width
        return HStack(spacing: gap) {
            ForEach(items.indices, id: \.self) { i in
                Button { select(i) } label: {
                    label(i).contentShape(Rectangle().inset(by: -3))
                }
                .buttonStyle(.plain)
                .id(items[i])
                .accessibilityAddTraits(index == i ? .isSelected : [])
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[i] = $0 }
            }
        }
        .foregroundStyle(Color.appPrimaryText)
        .background(Color.appCard, in: Theme.segmentShape)
        .overlay {
            HStack(spacing: gap) {
                ForEach(items.indices, id: \.self) { label($0) }
            }
            .foregroundStyle(onAccent)
            .background(accent)
            .mask { CategoryIndicator(widths: sizes, progress: progress) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay {
            // 仅在标签全部可见时支持拖动滑块，溢出时保留原生标签栏滚动。
            if fits && sizes.allSatisfy({ $0 > 0 }) {
                Color.clear.contentShape(Rectangle())
                    .simultaneousGesture(slider)
                    .accessibilityHidden(true)
            }
        }
    }

    private func select(_ i: Int) {
        withAnimation(animation) { selection = items[i] }
    }

    private func sliderPosition(_ x: CGFloat) -> CGFloat {
        CategoryPaging.sliderProgress(widths: sizes, from: 0, dx: x - sizes[0] / 2)
    }

    private var slider: some Gesture {
        let drag = DragGesture(minimumDistance: 12)
            .updating($sliderProgress) { value, state, _ in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                state = sliderPosition(value.location.x)
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                select(Int(sliderPosition(value.location.x).rounded()))
            }
        let tap = SpatialTapGesture().onEnded { value in
            select(Int(sliderPosition(value.location.x).rounded()))
        }
        return drag.exclusively(before: tap)
    }
}
