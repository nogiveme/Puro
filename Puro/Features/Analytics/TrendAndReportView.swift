import SwiftUI
import SwiftData
import Charts
import Foundation

/// 屏 5（深色稿）：净资产走势 + 资产月报。
struct TrendAndReportView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.appAccent) private var accent
    @Environment(\.displayCurrency) private var money
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \DailySnapshot.day) private var snapshots: [DailySnapshot]
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Query private var captured: [CaptureEntry]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = ChangePalette.defaultRedUpGreenDown

    @State private var range: TrendRange = .month3
    @State private var selectedDate: Date?

    private var points: [DailySnapshot] {
        SnapshotService.snapshots(for: range, in: snapshots)
    }

    private var latestNetWorth: Double {
        points.last?.netWorth ?? snapshots.last?.netWorth ?? 0
    }

    private var rangeChange: Double {
        guard let first = points.first, let last = points.last else { return 0 }
        return last.netWorth - first.netWorth
    }

    private var rangeChangePercent: Double {
        guard let first = points.first, let last = points.last, first.netWorth != 0 else { return 0 }
        return (last.netWorth - first.netWorth) / first.netWorth * 100
    }

    private var selectedPoint: DailySnapshot? {
        guard let selectedDate, !points.isEmpty else { return nil }
        return points.min {
            abs($0.day.timeIntervalSince(selectedDate)) < abs($1.day.timeIntervalSince(selectedDate))
        }
    }

    private var yDomain: ClosedRange<Double> {
        let values = points.map { money.amount($0.netWorth) }
        guard let minimum = values.min(), let maximum = values.max() else {
            return 0...1
        }
        let padding = maximum == minimum ? max(abs(maximum) * 0.01, 1) : (maximum - minimum) * 0.14
        return (minimum - padding)...(maximum + padding)
    }

    private var summary: PortfolioSummary {
        LedgerEngine.summary(accounts: accounts.filter { !$0.isArchived }, snapshots: snapshots)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                hero
                rangePicker
                chartSection
                if !accounts.isEmpty || !snapshots.isEmpty { reportSection }
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.top, 6)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .appScreenBackground()
        .navigationTitle("净资产走势")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        router.push(.allocation)
                    } label: {
                        Label("资产分配", systemImage: "chart.pie")
                    }
                    Button {
                        router.push(.settings)
                    } label: {
                        Label("设置", systemImage: "gearshape")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .appSymbol(.toolbar)
                        .foregroundStyle(Color.appSecondaryText)
                }
            }
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 8) {
            AmountText(value: latestNetWorth, style: .hero, hidden: amountsHidden)
            if points.count > 1 {
                ChangeChip(
                    text: money.formatted(rangeChange, signed: true),
                    tint: ChangePalette.tint(for: rangeChange, redUpGreenDown: redUpGreenDown),
                    percent: MoneyFormat.percent(rangeChangePercent)
                )
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Range picker

    private var rangePicker: some View {
        HStack(spacing: 6) {
            ForEach(TrendRange.allCases) { item in
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        range = item
                        selectedDate = nil
                    }
                } label: {
                    Text(item.title)
                        .appFont(.footnote)
                        .foregroundStyle(range == item ? accent : Color.appSecondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 28)
                        .background(
                            range == item ? accent.opacity(0.16) : Color.appElevated,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Chart

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if points.count > 1 {
                Chart {
                    ForEach(points, id: \.day) { point in
                        LineMark(
                            x: .value("日期", point.day),
                            y: .value("净值", money.amount(point.netWorth))
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }

                    if let selected = selectedPoint {
                        RuleMark(x: .value("选中", selected.day))
                            .foregroundStyle(Color.appTertiaryText.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                        PointMark(
                            x: .value("选中", selected.day),
                            y: .value("净值", money.amount(selected.netWorth))
                        )
                        .foregroundStyle(accent)
                        .symbolSize(70)
                        .annotation(
                            position: .top, spacing: 8,
                            overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))
                        ) {
                            tooltip(selected)
                        }
                    }
                }
                .accessibilityHidden(amountsHidden)
                .chartPlotStyle { plot in plot.clipped() }
                .chartXSelection(value: $selectedDate)
                .chartYScale(domain: yDomain)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { value in
                        AxisGridLine()
                            .foregroundStyle(Color.appStroke.opacity(0.55))
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(MoneyFormat.monthLabel(date))
                                    .appFont(.caption)
                                    .foregroundStyle(Color.appTertiaryText)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                            .foregroundStyle(Color.appStroke.opacity(0.45))
                    }
                }
                .frame(height: 230)
            } else {
                Text("还没有足够的净值记录")
                    .appFont(.subheadline)
                    .foregroundStyle(Color.appSecondaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 230)
            }
        }
    }

    private func tooltip(_ point: DailySnapshot) -> some View {
        HStack(spacing: 4) {
            Text(MoneyFormat.monthDay(point.day))
            Text("·")
            Text(money.formatted(point.netWorth)).privateAmount(width: 66)
        }
        .appNumber(.secondary)
        .foregroundStyle(Color.appPrimaryText)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.appCard, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 2)
    }

    // MARK: Report

    private var reportSection: some View {
        VStack(spacing: 10) {
            SectionCard {
                VStack(alignment: .leading, spacing: 16) {
                    Text("资产月报")
                        .appFont(.sectionTitle)
                        .foregroundStyle(Color.appPrimaryText)

                    let columns = typeSize >= .xxLarge
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                        : AnyLayout(HStackLayout(alignment: .top))
                    columns {
                        reportColumn(
                            title: "本月净资产变化",
                            value: money.formatted(monthInflow, signed: true),
                            tint: monthInflow >= 0 ? .appPositive : .appNegative
                        )
                        if typeSize < .xxLarge { Spacer() }
                        reportColumn(
                            title: summary.unknownCostCount == 0 ? "投资浮盈" : "已知成本持仓盈亏",
                            value: knownProfit,
                            tint: ChangePalette.tint(
                                for: summary.investmentProfitLoss,
                                redUpGreenDown: redUpGreenDown
                            )
                        )
                    }
                    if summary.unknownCostCount > 0 {
                        Text("有 \(summary.unknownCostCount) 项持仓成本待补，已计入资产，暂不计算盈亏。")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            let tiles = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            tiles {
                statTile(
                    title: "累计净资产变化",
                    value: money.formatted(cumulativeGain, signed: true),
                    tint: ChangePalette.tint(for: cumulativeGain, redUpGreenDown: redUpGreenDown)
                )
                statTile(
                    title: "本月记账净支出",
                    value: money.formatted(monthlyExpenses),
                    tint: .appPrimaryText
                )
            }
        }
    }

    private func reportColumn(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            Text(value)
                .appNumber(.row)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
                .privateAmount(alignment: .leading)
        }
    }

    private func statTile(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            Text(value)
                .appNumber(.row)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
                .privateAmount(alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardStyle(radius: 16)
    }

    // MARK: Derived metrics

    private var monthInflow: Double {
        let sorted = snapshots.sorted { $0.day < $1.day }
        guard let latest = sorted.last else { return 0 }
        let calendar = Calendar.current
        guard let monthStart = calendar.dateInterval(of: .month, for: latest.day)?.start else {
            return 0
        }
        guard let baseline = sorted.last(where: { $0.day < monthStart }) ?? sorted.first else {
            return 0
        }
        return latest.netWorth - baseline.netWorth
    }

    private var cumulativeGain: Double {
        let sorted = snapshots.sorted { $0.day < $1.day }
        guard let first = sorted.first, let last = sorted.last else { return 0 }
        return last.netWorth - first.netWorth
    }

    private var knownProfit: String {
        guard accounts.contains(where: { !$0.isArchived && $0.category == .investment && $0.hasKnownCost })
        else { return "—" }
        return money.formatted(summary.investmentProfitLoss, signed: true)
    }

    private var monthlyExpenses: Double {
        let calendar = Calendar.current
        let now = Date()
        return captured.filter {
            !$0.isVoided && calendar.isDate($0.occurredAt, equalTo: now, toGranularity: .month)
        }.reduce(0.0) { $0 + Double($1.expenseCents) / 100 }
    }
}

#Preview {
    NavigationStack {
        TrendAndReportView()
    }
    .environment(AppRouter())
    .modelContainer(PreviewSeeder.previewContainer())
}
