import SwiftUI

struct CandlePlot: View {
    let bars: [NetWorthCandle]
    let period: CandlePeriod
    let selected: Int?
    let window: CandleWindow
    let total: Int
    let inspect: (Int, Bool) -> Void
    let update: (CandleWindow) -> Void
    @Environment(\.displayCurrency) private var money
    @AppStorage(SettingsKey.redUpGreenDown) private var redUp = ChangePalette.defaultRedUpGreenDown

    var body: some View {
        let index = selected ?? bars.count - 1
        GeometryReader { proxy in
            let axis = CandleAxis(width: proxy.size.width, count: bars.count)
            let scale = PriceScale(bars: bars, height: proxy.size.height, top: selected == nil ? 10 : 34)
            ZStack(alignment: .topLeading) {
                grid(axis, scale)
                if let selected {
                    quotes(bars[selected])
                    crosshair(selected, axis, scale)
                }
                candles(axis, scale)
                CandleGestures(axis: axis, total: total, window: window, inspect: inspect, update: update)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("净资产 " + period.rawValue)
        .accessibilityValue(period.caption(bars[index].id) + " " + money.formatted(bars[index].close))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: inspect(min(index + 1, bars.count - 1), false)
            case .decrement: inspect(max(index - 1, 0), false)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "查看更早历史") {
            update(window.adjusted(total: total, scale: 1, drag: 1))
        }
        .accessibilityAction(named: "查看较新历史") {
            update(window.adjusted(total: total, scale: 1, drag: -1))
        }
    }

    @ViewBuilder
    private func grid(_ axis: CandleAxis, _ scale: PriceScale) -> some View {
        let right = axis.width - axis.labelWidth
        ForEach(0..<5, id: \.self) { i in
            let value = scale.minimum + scale.interval * Double(i)
            Rectangle().fill(Color.appStroke.opacity(0.6))
                .frame(width: max(1, right), height: 0.6)
                .offset(y: scale.y(value))
            Text(axisValue(value, interval: scale.interval))
                .appNumber(.secondary).foregroundStyle(Color.appSecondaryText)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: axis.labelWidth - 3, alignment: .trailing)
                .position(x: right + axis.labelWidth / 2, y: scale.y(value))
        }
        ForEach(axis.ticks, id: \.self) { i in
            if selected.map({ abs(axis.center($0) - axis.center(i)) >= 50 }) ?? true {
                Text(period.axisDate(bars[i].id))
                    .appNumber(.secondary).foregroundStyle(Color.appSecondaryText)
                    .lineLimit(1).minimumScaleFactor(0.65).frame(width: 42)
                    .position(x: axis.center(i), y: scale.bottom + 21)
            }
        }
    }

    private func candles(_ axis: CandleAxis, _ scale: PriceScale) -> some View {
        ForEach(bars.indices, id: \.self) { i in
            let bar = bars[i]
            let opening = bar.opening ?? bar.close
            let color = abs(opening - bar.close) < 0.005 ? Color.appSecondaryText
                : ChangePalette.tint(for: bar.close - opening, redUpGreenDown: redUp)
            let x = axis.center(i)
            if let h = bar.high, let l = bar.low {
                Rectangle().fill(color).frame(width: 1, height: max(1, scale.y(l) - scale.y(h)))
                    .position(x: x, y: (scale.y(h) + scale.y(l)) / 2)
            }
            Rectangle().fill(color)
                .frame(width: min(18, max(1, axis.step * 0.64)), height: max(2, abs(scale.y(opening) - scale.y(bar.close))))
                .position(x: x, y: (scale.y(opening) + scale.y(bar.close)) / 2)
        }
    }

    @ViewBuilder
    private func crosshair(_ index: Int, _ axis: CandleAxis, _ scale: PriceScale) -> some View {
        let x = axis.center(index)
        let y = scale.y(bars[index].close)
        Path { path in
            path.move(to: CGPoint(x: x, y: scale.top - 6))
            path.addLine(to: CGPoint(x: x, y: scale.bottom + 10))
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: axis.width - axis.labelWidth, y: y))
        }
        .stroke(Color.appSecondaryText.opacity(0.8), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
        Text(period.axisDate(bars[index].id)).appNumber(.secondary)
            .lineLimit(1).minimumScaleFactor(0.65)
            .frame(width: 42, height: 22)
            .foregroundStyle(Color.appCard)
            .background(Color.appPrimaryText, in: RoundedRectangle(cornerRadius: 4))
            .position(x: x, y: scale.bottom + 21)
    }

    private func quotes(_ bar: NetWorthCandle) -> some View {
        HStack(spacing: 4) {
            quote("开", bar.opening)
            quote("高", bar.high)
            quote("低", bar.low)
            quote("收", bar.close)
        }
    }

    private func quote(_ title: String, _ value: Double?) -> some View {
        HStack(spacing: 2) {
            Text(title).foregroundStyle(Color.appSecondaryText)
            Text(value.map { MoneyFormat.grouped(money.amount($0), decimals: MoneyFormat.hasFraction(money.amount($0))) } ?? "—")
        }
        .appFont(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
    }

    private func axisValue(_ value: Double, interval: Double) -> String {
        let amount = money.amount(value)
        let increment = abs(money.amount(interval))
        if increment >= 1_000_000 && abs(amount) >= 100_000_000 {
            return String(format: "%.2f亿", amount / 100_000_000)
        }
        if increment >= 100 && abs(amount) >= 10_000 {
            return String(format: "%.2f万", amount / 10_000)
        }
        return MoneyFormat.grouped(amount, decimals: increment < 1)
    }
}

private struct PriceScale {
    let minimum: Double
    let interval: Double
    let top: CGFloat
    let bottom: CGFloat

    init(bars: [NetWorthCandle], height: CGFloat, top: CGFloat) {
        let low = bars.map { min($0.low ?? $0.close, $0.opening ?? $0.close) }.min() ?? 0
        let high = bars.map { max($0.high ?? $0.close, $0.opening ?? $0.close) }.max() ?? 0
        let pad = high == low ? max(1, abs(high) * 0.01) : max(0.02, (high - low) * 0.06)
        self.top = top
        bottom = height - 34
        minimum = low - pad
        interval = (high - low + 2 * pad) / 4
    }

    func y(_ value: Double) -> CGFloat {
        bottom - (bottom - top) * CGFloat((value - minimum) / (4 * interval))
    }
}
