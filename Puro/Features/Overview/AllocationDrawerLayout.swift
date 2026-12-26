import Foundation

/// 视口变化时确定一次尺寸。手势只改变展开比例，图表和阴影的尺寸始终不变。
struct AllocationDrawerLayout {
    static let handleHeight: CGFloat = 80
    let height: CGFloat
    private let travel: CGFloat

    init(availableHeight: CGFloat) {
        height = max(Self.handleHeight, availableHeight - 24)
        travel = height - Self.handleHeight
    }

    func progress(expanded: Bool, translation: CGFloat) -> CGFloat {
        let start: CGFloat = expanded ? 1 : 0
        guard travel > 0 else { return start }
        return min(1, max(0, start - translation / travel))
    }

    func offset(progress: CGFloat) -> CGFloat {
        travel * (1 - progress)
    }

    func shouldExpand(expanded: Bool, translation: CGSize, predictedY: CGFloat) -> Bool {
        if abs(translation.width) < 6 && abs(translation.height) < 6 {
            return !expanded
        }
        return progress(expanded: expanded, translation: predictedY) > 0.5
    }
}
