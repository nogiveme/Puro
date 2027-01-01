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
                CandleDetail(shares: shares, snapshots: snapshots,
                             bars: NetWorthCandle.series(snapshots, period: period), period: $period)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CandleDetail: View {
    enum Detail: Hashable { case categories, report }

    let shares: [CategoryShare]
    let snapshots: [DailySnapshot]
    let bars: [NetWorthCandle]
    @Binding var period: CandlePeriod
    @State private var window = CandleWindow(count: CandlePeriod.day.initialCount)
    @State private var selected: Date?
    @State private var detail: Detail?
    @Environment(\.displayCurrency) private var money
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.redUpGreenDown) private var redUp = ChangePalette.defaultRedUpGreenDown

    private func tint(_ value: Double) -> Color {
        abs(value) < 0.005 ? .appSecondaryText : ChangePalette.tint(for: value, redUpGreenDown: redUp)
    }

    var body: some View {
        let range = window.range(total: bars.count)
        let visible = Array(bars[range])
        let index = visible.firstIndex { $0.id == selected }
        let bar = visible[index ?? visible.count - 1]
        GeometryReader { proxy in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        overview(bar)
                        controls
                            .padding(.top, 12)
                        CandlePlot(bars: visible, period: period, selected: index, window: window,
                                   total: bars.count, inspect: { i, toggle in
                            selected = toggle && index == i ? nil : visible[i].id
                        }, update: move)
                        .frame(height: min(350, max(248, proxy.size.height - 262)))
                        .padding(.top, 10)

                        Divider().padding(.top, 16)
                        HStack(spacing: 0) {
                            disclosure(.categories, "分类变动", icon: "chart.bar.fill")
                            Divider().frame(height: 16)
                            disclosure(.report, "资产月报", icon: "calendar")
                        }
                        .padding(.top, 4)
                        if let detail {
                            Group {
                                switch detail {
                                case .categories: contributions(bar)
                                case .report: AssetMonthlyReport(snapshots: snapshots)
                                }
                            }
                            .padding(.vertical, 12)
                            .id(detail)
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.screen)
                    .padding(.vertical, 18)
                }
                .scrollIndicators(.hidden)
                .onChange(of: detail) { _, value in
                    guard let value else { return }
                    withAnimation(reduceMotion ? nil : .snappy) { scroll.scrollTo(value, anchor: .bottom) }
                }
            }
        }
        .onChange(of: bars.last?.id) { _, _ in
            if window.offset == 0 { selected = nil }
        }
    }

    private func move(_ next: CandleWindow) {
        selected = nil
        window = next
    }

    private func overview(_ bar: NetWorthCandle) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("净资产").appFont(.subheadline)
                Spacer()
                Text(period.caption(bar.id)).appNumber(.secondary)
            }
            .foregroundStyle(Color.appSecondaryText)
            AmountText(value: bar.close, style: .hero)
            HStack(spacing: 10) {
                Text(period.changeLabel(bar.id)).appFont(.footnote).foregroundStyle(Color.appSecondaryText)
                if let delta = bar.change {
                    let signed = abs(delta) >= 0.005
                    Text(money.formatted(delta, signed: signed))
                    if let percent = bar.percent { Text(MoneyFormat.percent(percent, signed: signed)) }
                } else {
                    Text("暂无对比数据").appFont(.footnote)
                }
            }
            .appNumber(.subtotal)
            .foregroundStyle(tint(bar.change ?? 0))
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            ForEach(CandlePeriod.allCases, id: \.self) { item in
                Button {
                    guard item != period else { return }
                    move(CandleWindow(count: item.initialCount))
                    period = item
                } label: {
                    Text(item.rawValue)
                        .appFont(item == period ? .sectionTitle : .subheadline)
                        .foregroundStyle(item == period ? Color.appPrimaryText : .appSecondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .overlay(alignment: .bottom) {
                            if item == period {
                                Capsule().fill(Color.appPrimaryText).frame(width: 22, height: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(item == period ? .isSelected : [])
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                zoom("minus", "缩小，查看更多历史", scale: 1 / 1.5)
                Divider().frame(height: 14)
                zoom("plus", "放大，查看细节", scale: 1.5)
            }
            .background {
                RoundedRectangle(cornerRadius: 6).fill(Color.appBackground).frame(height: 30)
            }
        }
        .buttonStyle(.plain)
    }

    private func zoom(_ symbol: String, _ title: String, scale: CGFloat) -> some View {
        let next = window.adjusted(total: bars.count, scale: scale)
        return Button { move(next) } label: {
            Image(systemName: symbol).appSymbol(.small)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(next.range(total: bars.count) == window.range(total: bars.count))
        .accessibilityLabel(title)
    }

    private func disclosure(_ item: Detail, _ title: String, icon: String) -> some View {
        Button { detail = detail == item ? nil : item } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).appSymbol(.small)
                Text(title).appFont(.subheadline)
                Image(systemName: detail == item ? "chevron.up" : "chevron.down")
                    .appSymbol(.disclosure).foregroundStyle(Color.appSecondaryText)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(detail == item ? "已展开" : "已收起")
    }

    @ViewBuilder
    private func contributions(_ bar: NetWorthCandle) -> some View {
        if let values = bar.contributions {
            let changed = shares.filter { abs(values[$0.id] ?? 0) >= 0.005 }
            let missing = values.filter { key, _ in !shares.contains { $0.id == key } }.values.reduce(0, +)
            VStack(spacing: 12) {
                ForEach(changed) { item in
                    contribution(item.title, value: values[item.id] ?? 0, color: item.colors.stripe,
                                 debt: item.category.isLiability)
                }
                if abs(missing) >= 0.005 {
                    contribution("历史分类", value: missing, color: .appSecondaryText)
                } else if changed.isEmpty {
                    Text("各分类均无变动").appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                }
            }
        } else {
            Text("暂无分类对比数据").appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
        }
    }

    private func contribution(_ title: String, value: Double, color: Color, debt: Bool = false) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 18)
            Text(title).appFont(.subheadline)
            if debt { Text("负债增减反向计入").appFont(.caption).foregroundStyle(Color.appTertiaryText) }
            Spacer(minLength: 0)
            Text(money.formatted(value, signed: true)).appNumber(.subtotal)
                .foregroundStyle(tint(value)).layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

extension CandlePeriod {
    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    func changeLabel(_ date: Date) -> String {
        let current = calendar.isDate(date, equalTo: Date(), toGranularity: component)
        switch self {
        case .day: return current ? "今日" : "该日"
        case .week: return current ? "本周" : "该周"
        case .month: return current ? "本月" : "该月"
        }
    }

    func caption(_ date: Date) -> String {
        let fields = calendar.dateComponents([.year, .month, .day], from: date)
        switch self {
        case .day:
            return String(format: "%04d.%02d.%02d", fields.year ?? 0, fields.month ?? 0, fields.day ?? 0)
        case .week:
            let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
            return "\(calendar.component(.year, from: start)) · \(axisDate(start)) – \(axisDate(date))"
        case .month:
            return MoneyFormat.monthTitle(date)
        }
    }

    func axisDate(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        if self == .month { return String(format: "%02d.%02d", (parts.year ?? 0) % 100, parts.month ?? 0) }
        return String(format: "%02d.%02d", parts.month ?? 0, parts.day ?? 0)
    }
}
