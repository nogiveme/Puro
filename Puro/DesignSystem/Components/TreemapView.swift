import SwiftUI

struct TreemapEntry: Identifiable {
    let id: String
    let label: String
    let share: Double

    let amount: Double
    let colors: AssetColors
}

struct AllocationCaption: View {
    let entry: TreemapEntry
    var tint: Color = .appPrimaryText

    var body: some View {
        HStack(spacing: 4) {
            Text(entry.label)
            Text(MoneyFormat.sharePercent(entry.share))
                .privateAmount(width: 32, alignment: .leading, tint: tint)
        }
    }
}

/// 按面积比例铺满矩形的色块图（squarified treemap，纯函数便于单测）。
struct TreemapView: View {
    @Environment(\.displayCurrency) private var money
    let entries: [TreemapEntry]
    var onSelect: ((TreemapEntry) -> Void)?

    private struct PositionedBlock: Identifiable {
        let entry: TreemapEntry
        let frame: CGRect
        var id: String { entry.id }
    }

    var body: some View {
        GeometryReader { proxy in
            let frames = TreemapLayout.frames(
                values: entries.map(\.amount),
                in: CGRect(origin: .zero, size: proxy.size)
            )
            let blocks = entries.indices.map { index in
                PositionedBlock(
                    entry: entries[index],
                    frame: index < frames.count ? frames[index] : .zero
                )
            }
            ZStack(alignment: .topLeading) {
                ForEach(blocks) { block in
                    blockView(block)
                }
            }
        }
    }

    private func blockView(_ block: PositionedBlock) -> some View {
        let inset: CGFloat = 1.5
        let width = max(block.frame.width - inset * 2, 0)
        let height = max(block.frame.height - inset * 2, 0)
        return Button {
            onSelect?(block.entry)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                AllocationCaption(entry: block.entry, tint: block.entry.colors.onTile)
                    .appFont(.footnote)
                Text(money.formatted(block.entry.amount))
                    .privateAmount(width: 62, alignment: .leading, tint: block.entry.colors.onTile)
                    .appNumber(.subtotal)
            }
            .foregroundStyle(block.entry.colors.onTile)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, width < 80 ? 4 : 10)
            .padding(.vertical, 10)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(
                block.entry.colors.tile,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(width > 0 && height > 0 ? 1 : 0)
        .offset(x: block.frame.minX + inset, y: block.frame.minY + inset)
    }
}

enum TreemapLayout {

    /// 返回与 `values` 同序的矩形，总面积守恒。
    static func frames(values: [Double], in rect: CGRect) -> [CGRect] {
        guard !values.isEmpty else { return [] }
        guard rect.width > 0, rect.height > 0 else {
            return Array(repeating: .zero, count: values.count)
        }
        let total = values.reduce(0, +)
        guard total > 0 else {
            return Array(repeating: .zero, count: values.count)
        }

        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { CGFloat(max($0, 0) * scale) }

        var result = Array(repeating: CGRect.zero, count: values.count)
        let order = Array(values.indices).sorted { values[$0] > values[$1] }
        var free = rect
        var row: [Int] = []

        func worstRatio(_ rowIndices: [Int], shortestSide: CGFloat) -> CGFloat {
            guard !rowIndices.isEmpty else { return .greatestFiniteMagnitude }
            let sum = rowIndices.reduce(CGFloat(0)) { $0 + areas[$1] }
            guard sum > 0 else { return .greatestFiniteMagnitude }
            var maxArea = CGFloat(0)
            var minArea = CGFloat.greatestFiniteMagnitude
            for index in rowIndices {
                maxArea = max(maxArea, areas[index])
                minArea = min(minArea, areas[index])
            }
            guard minArea > 0, shortestSide > 0 else { return .greatestFiniteMagnitude }
            let sumSquared = sum * sum
            let sideSquared = shortestSide * shortestSide
            return max(sideSquared * maxArea / sumSquared, sumSquared / (sideSquared * minArea))
        }

        func flushRow() {
            guard !row.isEmpty else { return }
            let sum = row.reduce(CGFloat(0)) { $0 + areas[$1] }
            if sum <= 0 {
                row.removeAll()
                return
            }
            if free.width >= free.height {
                let columnWidth = min(sum / max(free.height, 1), free.width)
                var y = free.minY
                for index in row {
                    let rawHeight = columnWidth > 0 ? areas[index] / columnWidth : 0
                    let height = min(rawHeight, free.maxY - y)
                    result[index] = CGRect(
                        x: free.minX,
                        y: y,
                        width: columnWidth,
                        height: max(height, 0)
                    )
                    y += max(height, 0)
                }
                free = CGRect(
                    x: free.minX + columnWidth,
                    y: free.minY,
                    width: max(free.width - columnWidth, 0),
                    height: free.height
                )
            } else {
                let rowHeight = min(sum / max(free.width, 1), free.height)
                var x = free.minX
                for index in row {
                    let rawWidth = rowHeight > 0 ? areas[index] / rowHeight : 0
                    let width = min(rawWidth, free.maxX - x)
                    result[index] = CGRect(
                        x: x,
                        y: free.minY,
                        width: max(width, 0),
                        height: rowHeight
                    )
                    x += max(width, 0)
                }
                free = CGRect(
                    x: free.minX,
                    y: free.minY + rowHeight,
                    width: free.width,
                    height: max(free.height - rowHeight, 0)
                )
            }
            row.removeAll()
        }

        var cursor = 0
        while cursor < order.count {
            let index = order[cursor]
            let shortest = min(free.width, free.height)
            if row.isEmpty
                || worstRatio(row + [index], shortestSide: shortest)
                    <= worstRatio(row, shortestSide: shortest) {
                row.append(index)
                cursor += 1
            } else {
                flushRow()
            }
        }
        flushRow()
        return result
    }
}
