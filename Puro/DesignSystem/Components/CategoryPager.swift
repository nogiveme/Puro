import SwiftUI

enum CategoryPaging {
    static let gap: CGFloat = 6

    static func horizontal(_ translation: CGSize) -> Bool {
        abs(translation.width) > abs(translation.height) * 1.5
    }

    static func destination(from index: Int, count: Int, translation: CGSize, predicted: CGSize) -> Int {
        let dx = translation.width
        guard horizontal(translation), abs(dx) >= 24,
              abs(dx) >= 54 || (abs(predicted.width) >= 100 && predicted.width.sign == dx.sign)
        else { return index }
        return min(count - 1, max(0, index + (dx < 0 ? 1 : -1)))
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
        return Capsule().path(in: frame)
    }
}

/// Only the selected page determines the vertical scroll extent.
private struct PageLayout: Layout {
    let index: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.indices.contains(index) else { return .zero }
        let size = subviews[index].sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for page in subviews {
            page.place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: nil))
        }
    }
}

struct CategoryPager<Item: Hashable, Page: View>: View {
    let items: [Item]
    @Binding var selection: Item
    let titles: [String]
    let pages: [Page]
    let spacing: CGFloat

    @Environment(\.appAccent) private var accent
    @Environment(\.appOnAccent) private var onAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var widths: [Int: CGFloat] = [:]
    @State private var width: CGFloat = 0
    @State private var delta: CGFloat = 0
    @GestureState private var axis: Axis? = nil

    init(items: [Item], selection: Binding<Item>, spacing: CGFloat = 16,
         title: (Item) -> String, @ViewBuilder page: (Item) -> Page) {
        self.items = items
        self._selection = selection
        titles = items.map(title)
        pages = items.map(page)
        self.spacing = spacing
    }

    private var index: Int { items.firstIndex(of: selection) ?? 0 }
    private var progress: CGFloat { CGFloat(index) + delta }
    private var sizes: [CGFloat] { items.indices.map { widths[$0] ?? 0 } }
    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.30) }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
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
            PageLayout(index: index) {
                ForEach(items.indices, id: \.self) { i in
                    pages[i]
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.horizontal, Theme.Spacing.screen)
                        .offset(x: (CGFloat(i) - progress) * width)
                        .opacity(width == 0 && i != index ? 0 : 1)
                        .allowsHitTesting(i == index)
                        .accessibilityHidden(i != index)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(swipe(slider: false))
            .padding(.horizontal, -Theme.Spacing.screen)
        }
        .onChange(of: axis) { _, direction in
            if direction == nil && delta != 0 { withAnimation(animation) { delta = 0 } }
        }
    }

    private func label(_ i: Int) -> some View {
        Text(titles[i]).appFont(.sectionTitle).fixedSize()
            .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var strip: some View {
        let gap = CategoryPaging.gap
        let fits = sizes.reduce(0, +) + gap * CGFloat(items.count - 1) <= width - 2 * Theme.Spacing.screen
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
        .background(Color.appCard, in: Capsule())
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
        .simultaneousGesture(swipe(slider: true), including: fits ? .all : .subviews)
    }

    private func select(_ i: Int) {
        withAnimation(animation) {
            delta = 0
            selection = items[i]
        }
    }

    private func swipe(slider: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($axis) { value, state, _ in
                if state == nil { state = CategoryPaging.horizontal(value.translation) ? .horizontal : .vertical }
            }
            .onChanged { value in
                guard axis != .vertical, CategoryPaging.horizontal(value.translation), width > 0 else { return }
                if slider {
                    delta = CategoryPaging.sliderProgress(widths: sizes, from: index, dx: value.translation.width) - CGFloat(index)
                } else {
                    let raw = -value.translation.width / width
                    let low: CGFloat = index == 0 ? 0 : -1
                    let high: CGFloat = index == items.count - 1 ? 0 : 1
                    delta = min(high, max(low, raw))
                }
            }
            .onEnded { value in
                guard axis != .vertical else { return }
                if slider {
                    select(Int(progress.rounded()))
                } else {
                    select(CategoryPaging.destination(from: index, count: items.count,
                        translation: value.translation, predicted: value.predictedEndTranslation))
                }
            }
    }
}
