import SwiftUI
import SwiftData

/// 始终展示当前月报，图中选中的历史柱只影响分类变动。
struct AssetMonthlyReport: View {
    let snapshots: [DailySnapshot]
    @Query private var accounts: [AssetAccount]
    @Query private var captured: [CaptureEntry]
    @Environment(\.displayCurrency) private var money
    @AppStorage(SettingsKey.redUpGreenDown) private var redUp = ChangePalette.defaultRedUpGreenDown

    var body: some View {
        let summary = LedgerEngine.summary(accounts: accounts, snapshots: [])
        let hasCost = accounts.contains { !$0.isArchived && $0.category == .investment && $0.hasKnownCost }
        let latest = snapshots.last?.netWorth ?? 0
        let first = snapshots.first?.netWorth ?? latest
        VStack(spacing: 12) {
            row("本月净资产变化", Self.monthChange(snapshots))
            row(summary.unknownCostCount == 0 ? "投资浮盈" : "已知成本持仓盈亏",
                hasCost ? summary.investmentProfitLoss : nil)
            if summary.unknownCostCount > 0 {
                Text("有 \(summary.unknownCostCount) 项持仓成本待补，已计入资产，暂不计算盈亏。")
                    .appFont(.caption).foregroundStyle(Color.appSecondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            row("累计净资产变化", latest - first)
            row("本月记账净支出", monthlyExpenses, signed: false)
        }
        .privacySensitive()
    }

    private func row(_ title: String, _ value: Double?, signed: Bool = true) -> some View {
        let amount = value ?? 0
        let tint = signed && abs(amount) >= 0.005
            ? ChangePalette.tint(for: amount, redUpGreenDown: redUp) : Color.appPrimaryText
        return HStack {
            Text(title).appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
            Spacer(minLength: 4)
            Text(value.map { money.formatted($0, signed: signed && abs($0) >= 0.005) } ?? "—")
                .appNumber(.subtotal).foregroundStyle(tint).layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    static func monthChange(_ snapshots: [DailySnapshot], calendar: Calendar = .current) -> Double {
        guard let latest = snapshots.last,
              let start = calendar.dateInterval(of: .month, for: latest.day)?.start,
              let baseline = snapshots.last(where: { $0.day < start }) ?? snapshots.first else { return 0 }
        return latest.netWorth - baseline.netWorth
    }

    private var monthlyExpenses: Double {
        let now = Date()
        let calendar = Calendar.current
        return captured.lazy.filter {
            !$0.isVoided && calendar.isDate($0.occurredAt, equalTo: now, toGranularity: .month)
        }.reduce(0.0) { $0 + Double($1.expenseCents) / 100 }
    }
}
