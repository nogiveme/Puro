import SwiftUI
import SwiftData

struct NetWorthHistory: View {
    let shares: [CategoryShare]
    @Query(sort: \DailySnapshot.day) private var snapshots: [DailySnapshot]
    @State private var period: CandlePeriod = .day
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        Group {
            if hidden || redaction.contains(.privacy) {
                Label("金额已隐藏", systemImage: "eye.slash").foregroundStyle(Color.appSecondaryText)
            } else if snapshots.isEmpty {
                Text("暂无净资产记录").foregroundStyle(Color.appSecondaryText)
            } else {
                CandleDetail(shares: shares, bars: NetWorthCandle.series(snapshots, period: period),
                             period: $period)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CandleDetail: View {
    let shares: [CategoryShare]
    let bars: [NetWorthCandle]
    @Binding var period: CandlePeriod
    @State private var selected: Date?
    @Environment(\.displayCurrency) private var money
    @AppStorage(SettingsKey.redUpGreenDown) private var redUp = ChangePalette.defaultRedUpGreenDown

    private func tint(_ value: Double) -> Color {
        abs(value) < 0.005 ? .appSecondaryText : ChangePalette.tint(for: value, redUpGreenDown: redUp)
    }

    private func compact(_ value: Double) -> String {
        let amount = money.amount(value)
        if abs(amount) >= 100_000_000 { return String(format: "%.2f亿", amount / 100_000_000) }
        if abs(amount) >= 10_000 { return String(format: "%.2f万", amount / 10_000) }
        return MoneyFormat.grouped(amount, decimals: MoneyFormat.hasFraction(amount))
    }

    var body: some View {
        let index = bars.firstIndex { $0.id == selected } ?? bars.count - 1
        let bar = bars[index]
        ScrollView {
            VStack(spacing: 16) {
                overview(bar)
                plot(index)
                let periods = CandlePeriod.allCases
                let current = periods.firstIndex(of: period) ?? 0
                DrawerPicker(titles: periods.map(\.rawValue), selected: current, progress: CGFloat(current)) {
                    selected = nil
                    period = periods[$0]
                }
                contributions(bar)
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.vertical, 14)
        }
        .scrollIndicators(.hidden)
    }

    private func overview(_ bar: NetWorthCandle) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text("净资产")
                Spacer()
                Text(bar.id, format: .dateTime.year().month(.twoDigits).day(.twoDigits))
            }
            .appFont(.subheadline)
            .foregroundStyle(Color.appSecondaryText)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(money.formatted(bar.close)).appNumber(.hero).fixedSize()
                    Spacer()
                    change(bar).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    AmountText(value: bar.close, style: .hero)
                    change(bar)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                quote("开", bar.opening)
                quote("高", bar.high)
                quote("低", bar.low)
                quote("收", bar.close)
            }
        }
    }

    private func quote(_ label: String, _ amount: Double?) -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(Color.appSecondaryText)
            Text(amount.map(compact) ?? "—").monospacedDigit()
        }
        .appFont(.caption)
        .lineLimit(1).minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func change(_ bar: NetWorthCandle) -> some View {
        HStack(spacing: 6) {
            if let delta = bar.change {
                Text(money.formatted(delta, signed: true))
                if let percent = bar.percent { Text(MoneyFormat.percent(percent)) }
            } else {
                Text("暂无对比数据")
            }
        }
        .appNumber(.subtotal)
        .foregroundStyle(tint(bar.change ?? 0))
    }

    private func contributions(_ bar: NetWorthCandle) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(period.title).appFont(.listTitle)
                Spacer()
                if let delta = bar.change {
                    Text("合计 " + money.formatted(delta, signed: true))
                        .appNumber(.subtotal).foregroundStyle(tint(delta))
                }
            }
            .padding(.bottom, 6)
            if let values = bar.contributions {
                ForEach(shares) { item in
                    contribution(item.title, value: values[item.id] ?? 0, color: item.colors.stripe,
                                 debt: item.category.isLiability)
                }
                let missing = values.keys.filter { key in !shares.contains { $0.id == key } }
                if missing.contains(where: { values[$0] != 0 }) {
                    contribution("历史分类", value: missing.reduce(0) { $0 + (values[$1] ?? 0) },
                                 color: .appSecondaryText)
                }
            } else {
                Text("暂无分类对比数据").appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                    .padding(.vertical)
            }
        }
    }

    private func contribution(_ title: String, value: Double, color: Color, debt: Bool = false) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 18)
            Text(title).appFont(.subheadline)
            if debt { Text("负债增减反向计入").appFont(.caption).foregroundStyle(Color.appTertiaryText) }
            Spacer(minLength: 0)
            Text(money.formatted(value, signed: abs(value) >= 0.005))
                .appNumber(.row).foregroundStyle(tint(value)).layoutPriority(1)
        }
        .frame(minHeight: 43)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 13) }
        .accessibilityElement(children: .combine)
    }

    private func plot(_ index: Int) -> some View {
        let low = bars.map { min($0.low ?? $0.close, $0.opening ?? $0.close) }.min() ?? 0
        let high = bars.map { max($0.high ?? $0.close, $0.opening ?? $0.close) }.max() ?? 0
        let pad = max(0.02, (high - low) * 0.06)
        let span = high - low + 2 * pad
        let base = low - pad
        return GeometryReader { proxy in
            let width = max(1, proxy.size.width - 66)
            let step = width / CGFloat(bars.count)
            let height = proxy.size.height - 32
            let y: (Double) -> CGFloat = { 6 + height * CGFloat(1 - ($0 - base) / span) }
            ZStack(alignment: .topLeading) {
                ForEach(0..<5, id: \.self) { i in
                    let value = base + span * Double(i) / 4
                    Rectangle().fill(Color.appStroke.opacity(0.55))
                        .frame(width: width, height: 0.6).offset(y: y(value))
                    Text(axisValue(value, interval: span / 4)).appNumber(.secondary).foregroundStyle(Color.appSecondaryText)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: 64, alignment: .trailing)
                        .position(x: width + 34, y: y(value))
                }
                candles(index: index, step: step, height: height, y: y)
                HStack {
                    ForEach(tickIndices, id: \.self) { i in
                        if i > 0 { Spacer() }
                        Text(axisDate(bars[i].id)).appNumber(.secondary).foregroundStyle(Color.appSecondaryText)
                    }
                }
                .frame(width: width)
                .offset(y: height + 14)
            }
            .frame(width: width, height: proxy.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { point in inspect(point.x, step: step) }
            .gesture(LongPressGesture(minimumDuration: 0.3)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { phase in
                    if case .second(true, let drag?) = phase { inspect(drag.location.x, step: step) }
                })
        }
        .frame(height: 210)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("净资产 K 线")
        .accessibilityValue(axisDate(bars[index].id) + " " + money.formatted(bars[index].close))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selected = bars[min(index + 1, bars.count - 1)].id
            case .decrement: selected = bars[max(index - 1, 0)].id
            @unknown default: break
            }
        }
    }

    private func candles(index: Int, step: CGFloat, height: CGFloat,
                         y: @escaping (Double) -> CGFloat) -> some View {
        ForEach(bars.indices, id: \.self) { i in
            let bar = bars[i]
            let x = step * (CGFloat(i) + 0.5)
            let opening = bar.opening ?? bar.close
            let color = tint(bar.close - opening)
            if i == index {
                RoundedRectangle(cornerRadius: 4).fill(Color.appPrimaryText.opacity(0.07))
                    .frame(width: min(28, step), height: height + 12)
                    .position(x: x, y: height / 2 + 6)
            }
            if let h = bar.high, let l = bar.low {
                Rectangle().fill(color).frame(width: 1.2, height: max(1, y(l) - y(h)))
                    .position(x: x, y: (y(h) + y(l)) / 2)
            }
            Rectangle().fill(color)
                .frame(width: min(18, step * 0.62), height: max(2, abs(y(opening) - y(bar.close))))
                .position(x: x, y: (y(opening) + y(bar.close)) / 2)
        }
    }

    private func inspect(_ x: CGFloat, step: CGFloat) {
        selected = bars[min(bars.count - 1, max(0, Int(x / step)))].id
    }

    private var tickIndices: [Int] {
        let count = min(bars.count, 4)
        return (0..<count).map { $0 * (bars.count - 1) / max(1, count - 1) }
    }

    private func axisValue(_ value: Double, interval: Double) -> String {
        // 大额资产小幅变化时，避免缩写让整条纵轴显示相同的数。
        let amount = money.amount(value)
        let increment = abs(money.amount(interval))
        if increment >= 1_000_000 || (abs(amount) < 100_000_000 && increment >= 100) {
            return compact(value)
        }
        return MoneyFormat.grouped(amount, decimals: increment < 1)
    }

    private func axisDate(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        if period == .month { return String(format: "%02d.%02d", (parts.year ?? 0) % 100, parts.month ?? 0) }
        return String(format: "%02d.%02d", parts.month ?? 0, parts.day ?? 0)
    }
}
