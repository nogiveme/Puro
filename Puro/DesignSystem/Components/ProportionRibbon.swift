import SwiftUI

/// 首页左侧的多色比例色带，段高与金额成正比。
struct ProportionRibbon: View {
    struct Segment: Identifiable {
        let id: String
        let color: Color
        let value: Double
    }

    let segments: [Segment]
    var width: CGFloat = 6
    var spacing: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let total = max(segments.reduce(0) { $0 + max($1.value, 0) }, 1)
            let gapCount = CGFloat(max(segments.count - 1, 0))
            let usable = max(proxy.size.height - gapCount * spacing, 1)
            VStack(spacing: spacing) {
                ForEach(segments) { segment in
                    RoundedRectangle(cornerRadius: width / 2, style: .continuous)
                        .fill(segment.color)
                        .frame(height: max(usable * (max(segment.value, 0) / total), 0))
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: width)
        .accessibilityHidden(true)
    }
}
