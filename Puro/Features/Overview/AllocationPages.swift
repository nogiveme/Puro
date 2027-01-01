import SwiftUI
import UIKit

enum AllocationPage: Int, CaseIterable {
    case assets, history

    var title: String { self == .assets ? "总资产" : "资产 K 线" }

    static func destination(for translation: CGPoint) -> Self? {
        guard abs(translation.x) >= 34, abs(translation.x) > 1.15 * abs(translation.y) else { return nil }
        return translation.x < 0 ? .history : .assets
    }
}

struct AllocationPages: View {
    let shares: [CategoryShare]
    let open: (Route) -> Void
    let page: AllocationPage
    let select: (AllocationPage) -> Void

    var body: some View {
        VStack(spacing: 6) {
            picker
                .padding(.horizontal, Theme.Spacing.screen)
                .padding(.top, 8)

            Group {
                switch page {
                case .assets:
                    AllocationView(embedded: true, overviewShares: shares, onOpenCategory: open)
                case .history:
                    NetWorthHistory(shares: shares)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var picker: some View {
        let shape = Theme.segmentShape
        return HStack(spacing: 0) {
            ForEach(AllocationPage.allCases, id: \.self) { item in
                Button { select(item) } label: {
                    Text(item.title).appFont(.sectionTitle)
                        .foregroundStyle(page == item ? Color.appCard : Color.appPrimaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .background {
            GeometryReader { proxy in
                let width = proxy.size.width / 2
                shape.fill(Color.appPrimaryText)
                    .frame(width: width)
                    .offset(x: page == .history ? width : 0)
            }
            .background(Color.appBackground, in: shape)
            .padding(.vertical, 2)
        }
    }
}

/// 整个抽屉共用一个单指翻页手势。纵向滚动、长按查价和双指缩放各自处理。
struct AllocationSwipe: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let select: (AllocationPage) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended, let page = AllocationPage.destination(for: pan.translation(in: nil)) else { return }
        select(page)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.x) > 1.15 * abs(velocity.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }
}
