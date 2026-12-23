import SwiftUI
import Foundation

/// 投资行右侧的迷你 5 日走势线。
struct SparklineView: View {
    let points: [Double]
    let color: Color
    var size: CGSize = CGSize(width: 56, height: 26)

    var body: some View {
        GeometryReader { proxy in
            let normalized = Self.normalized(points)
            Path { path in
                guard normalized.count > 1 else { return }
                let inset: CGFloat = 3
                let height = max(proxy.size.height - inset * 2, 1)
                let width = max(proxy.size.width, 1)
                for (index, value) in normalized.enumerated() {
                    let x = width * CGFloat(index) / CGFloat(normalized.count - 1)
                    let y = inset + height * (1 - CGFloat(value))
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    /// 归一化到 0…1；全等时画水平中线。
    static func normalized(_ points: [Double]) -> [Double] {
        guard let minimum = points.min(), let maximum = points.max(), points.count > 1 else {
            return points.map { _ in 0.5 }
        }
        let span = maximum - minimum
        guard span > 0.0001 else { return points.map { _ in 0.5 } }
        return points.map { ($0 - minimum) / span }
    }
}
