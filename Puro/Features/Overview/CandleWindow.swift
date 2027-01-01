import Foundation

/// offset 是右侧暂不可见的柱数。限制单屏密度，不截断可平移的历史。
struct CandleWindow: Equatable {
    var count: Int
    var offset = 0

    func range(total: Int) -> Range<Int> {
        let length = min(total, count)
        let end = max(length, total - offset)
        return (end - length)..<end
    }

    func adjusted(total: Int, scale: CGFloat, drag: CGFloat = 0, anchor: CGFloat = 1) -> Self {
        let visible = range(total: total)
        let desired = CGFloat(visible.count) / max(0.01, scale)
        let length = min(total, max(8, min(120, Int(desired.rounded()))))
        let shift = CGFloat(visible.count - length) * (1 - anchor) + drag * CGFloat(length)
        let newOffset = total - visible.upperBound + Int(shift.rounded())
        return Self(count: length, offset: max(0, min(total - length, newOffset)))
    }
}

/// 柱体、日期、十字线和触摸命中使用同一个横坐标系。
struct CandleAxis {
    let width: CGFloat
    let count: Int
    let inset: CGFloat = 20
    let labelWidth: CGFloat = 64

    var plotWidth: CGFloat { max(1, width - inset - labelWidth) }
    var step: CGFloat { plotWidth / CGFloat(max(count, 1)) }

    func center(_ index: Int) -> CGFloat { inset + (CGFloat(index) + 0.5) * step }

    func index(at x: CGFloat) -> Int {
        max(0, min(count - 1, Int(floor((x - inset) / step))))
    }

    var ticks: [Int] {
        guard count > 1 else { return count == 1 ? [0] : [] }
        // 均分后还要取整到柱心，两根刻度之间至少留出一个完整日期的宽度。
        let minStride = max(1, Int(ceil(48 / step)))
        let intervals = max(1, min((count - 1) / minStride, Int((center(count - 1) - center(0)) / 58)))
        return (0...intervals).map { Int((Double($0 * (count - 1)) / Double(intervals)).rounded()) }
    }
}
