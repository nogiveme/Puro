import SwiftUI

struct AllocationSheet: View {
    let segments: [CategoryShare]
    let handleHeight: CGFloat
    @Binding var expanded: Bool
    let open: (Route) -> Void
    @State private var page: AllocationPage = .assets

    @Environment(PrivacyManager.self) private var privacy: PrivacyManager?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var compact: PresentationDetent { .height(handleHeight) }

    var body: some View {
        GeometryReader { proxy in
            if privacy?.isLocked == true {
                Color.appBackground.ignoresSafeArea()
            } else {
                VStack(spacing: 0) {
                    handle
                    AllocationPages(shares: segments, open: open, page: page, select: select)
                        .frame(height: max(0, proxy.size.height - handleHeight))
                        .clipped()
                        .allowsHitTesting(expanded)
                        .accessibilityHidden(!expanded)
                }
                .clipped()
                .contentShape(Rectangle())
                .gesture(AllocationSwipe(enabled: expanded, select: select))
            }
        }
        .presentationDetents([compact, .large], selection: Binding(
            get: { expanded ? .large : compact },
            set: { expanded = $0 == .large }
        ))
        .presentationBackgroundInteraction(.enabled(upThrough: compact))
        .presentationContentInteraction(.resizes)
        .presentationDragIndicator(.hidden)
        .interactiveDismissDisabled()
        .accessibilityAction(.escape) { expanded = false }
    }

    private func select(_ destination: AllocationPage) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { page = destination }
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .default) { expanded.toggle() }
    }

    private var handle: some View {
        VStack(spacing: 24) {
            Capsule().fill(Color.appTertiaryText.opacity(0.6)).frame(width: 36, height: 4)
            AllocationBar(segments: segments.filter { $0.total > 0 })
        }
        .padding(.horizontal, Theme.Spacing.screen)
        .frame(maxWidth: .infinity)
        .frame(height: handleHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(expanded ? "收起资产分配" : "展开资产分配")
        .accessibilityAddTraits(.isButton)
        .onTapGesture { toggle() }
        .accessibilityAction { toggle() }
    }
}

struct AllocationBar: View {
    let segments: [CategoryShare]
    private let height: CGFloat = 18
    @Environment(\.redactionReasons) private var redactionReasons
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false

    var body: some View {
        if amountsHidden || redactionReasons.contains(.privacy) {
            AmountMask(height: height)
        } else if segments.isEmpty {
            Color.clear.frame(height: height)
        } else {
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
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
            .frame(height: height)
            .privacySensitive()
        }
    }
}
