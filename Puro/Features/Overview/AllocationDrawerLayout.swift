import SwiftUI

/// 位移以展开位置为原点，向下为正。只在显示时施加阻尼，接管时保留原始位移。
struct AllocationDrawerLayout {
    static let handleHeight: CGFloat = 80
    static let overscrollLimit: CGFloat = 18
    let height: CGFloat
    let travel: CGFloat

    init(availableHeight: CGFloat, handleHeight: CGFloat = AllocationDrawerLayout.handleHeight) {
        height = max(handleHeight, availableHeight - 24)
        travel = height - handleHeight
    }

    func target(expanded: Bool) -> CGFloat {
        expanded ? 0 : travel
    }

    func offset(_ position: CGFloat) -> CGFloat {
        guard travel > 0 else { return 0 }
        let bounded = min(travel, max(0, position))
        let excess = position - bounded
        return bounded + excess / (1 + abs(excess) / Self.overscrollLimit)
    }

    func progress(at position: CGFloat) -> CGFloat {
        guard travel > 0 else { return 0 }
        return min(1, max(0, 1 - position / travel))
    }

    struct Drag {
        let origin: CGFloat
        private(set) var position: CGFloat
        private(set) var isTap = true

        init(origin: CGFloat) {
            self.origin = origin
            position = origin
        }

        mutating func update(_ translation: CGSize) {
            position = origin + translation.height
            if abs(translation.width) >= 6 || abs(translation.height) >= 6 {
                isTap = false
            }
        }

        func shouldExpand(expanded: Bool, predictedY: CGFloat, travel: CGFloat) -> Bool {
            isTap ? !expanded : origin + predictedY < travel / 2
        }
    }

    struct Snap {
        private static let duration = 0.36
        private static let bounce = 0.06
        private static let spring = Spring(duration: duration, bounce: bounce)
        let from: CGFloat
        let to: CGFloat
        let velocity: CGFloat
        let start: TimeInterval

        var animation: Animation {
            let distance = to - from
            let speed = abs(distance) > 1 ? Double(velocity / distance) : 0
            return .interpolatingSpring(duration: Self.duration, bounce: Self.bounce, initialVelocity: speed)
        }

        func position(at time: TimeInterval) -> CGFloat {
            let elapsed = max(0, time - start)
            guard !finished(at: time) else { return to }
            return Self.spring.value(
                fromValue: from, toValue: to, initialVelocity: velocity, time: elapsed
            )
        }

        func finished(at time: TimeInterval) -> Bool {
            time - start >= Self.spring.settlingDuration
        }
    }
}
