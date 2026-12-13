import SwiftUI
import SwiftData
import Charts
import Foundation

/// 屏 5（深色稿）：净资产走势 + 资产月报。
struct TrendAndReportView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.appAccent) private var accent
    @Query(sort: \DailySnapshot.day) private var snapshots: [DailySnapshot]
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = false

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
        let values = points.map(\.netWorth)
        guard let minimum = values.min(), let maximum = values.max(), minimum < maximum else {
            return 0...1
        }
        let padding = (maximum - minimum) * 0.14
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
                reportSection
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
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.appSecondaryText)
                }
            }
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 8) {
            AmountText(value: latestNetWorth, size: 40, hidden: amountsHidden)
            ChangeChip(
                text: "\(MoneyFormat.currency(rangeChange, signed: true)) (\(MoneyFormat.percent(rangeChangePercent)))",
                tint: ChangePalette.tint(for: rangeChange, redUpGreenDown: redUpGreenDown)
            )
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
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(range == item ? accent : Color.appSecondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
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
                        AreaMark(
                            x: .value("日期", point.day),
                            y: .value("净值", point.netWorth)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [accent.opacity(0.30), accent.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }

                    ForEach(points, id: \.day) { point in
                        LineMark(
                            x: .value("日期", point.day),
                            y: .value("净值", point.netWorth)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }

                    if let selected = selectedPoint {
                        RuleMark(x: .value("选中", selected.day))
                            .foregroundStyle(Color.appTertiaryText.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                        PointMark(
                            x: .value("选中", selected.day),
                            y: .value("净值", selected.netWorth)
                        )
                        .foregroundStyle(accent)
                        .symbolSize(70)
                        .annotation(position: .top, spacing: 8) {
                            tooltip(selected)
                        }
                    }
                }
                .chartXSelection(value: $selectedDate)
                .chartYScale(domain: yDomain)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { value in
                        AxisGridLine()
                            .foregroundStyle(Color.appStroke.opacity(0.55))
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(MoneyFormat.monthLabel(date))
                                    .font(.system(size: 10))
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
                    .font(.system(size: 14))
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
            Text(amountsHidden ? "¥••••" : MoneyFormat.currency(point.netWorth))
        }
        .font(.appNumber(11, weight: .medium))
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.appPrimaryText)

                    HStack(alignment: .top) {
                        reportColumn(
                            title: "本月净流入",
                            value: MoneyFormat.currency(monthInflow, signed: true),
                            tint: monthInflow >= 0 ? .appPositive : .appNegative
                        )
                        Spacer()
                        reportColumn(
                            title: "投资盈亏",
                            value: MoneyFormat.currency(summary.investmentProfitLoss, signed: true),
                            tint: ChangePalette.tint(
                                for: summary.investmentProfitLoss,
                                redUpGreenDown: redUpGreenDown
                            )
                        )
                    }
                }
            }

            HStack(spacing: 10) {
                statTile(
                    title: "累计收益",
                    value: MoneyFormat.currency(cumulativeGain, signed: true),
                    tint: ChangePalette.tint(for: cumulativeGain, redUpGreenDown: redUpGreenDown)
                )
                statTile(
                    title: "年化收益",
                    value: MoneyFormat.percent(annualizedReturn),
                    tint: ChangePalette.tint(
                        for: annualizedReturn,
                        redUpGreenDown: redUpGreenDown
                    )
                )
            }
        }
    }

    private func reportColumn(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)
            Text(amountsHidden ? "••••••" : value)
                .font(.appNumber(17, weight: .semibold))
                .foregroundStyle(tint)
        }
    }

    private func statTile(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)
            Text(amountsHidden ? "••••" : value)
                .font(.appNumber(16, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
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
        guard let baseline = sorted.first(where: { $0.day >= monthStart && $0.day < latest.day }) else {
            return 0
        }
        return latest.netWorth - baseline.netWorth
    }

    private var cumulativeGain: Double {
        let sorted = snapshots.sorted { $0.day < $1.day }
        guard let first = sorted.first, let last = sorted.last else { return 0 }
        return last.netWorth - first.netWorth
    }

    private var annualizedReturn: Double {
        let sorted = snapshots.sorted { $0.day < $1.day }
        guard let first = sorted.first,
              let last = sorted.last,
              first.netWorth > 0
        else { return 0 }
        let days = max(last.day.timeIntervalSince(first.day) / 86_400, 1)
        let ratio = last.netWorth / first.netWorth
        return (pow(ratio, 365 / days) - 1) * 100
    }
}

#Preview {
    NavigationStack {
        TrendAndReportView()
    }
    .environment(AppRouter())
    .modelContainer(PreviewSeeder.previewContainer())
}
