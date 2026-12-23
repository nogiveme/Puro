import Foundation
import SwiftData

/// 与设计稿完全一致的演示数据。
///
/// 设计稿口径：
/// - 净资产 ¥428,650 = 总资产 ¥455,650 - 负债 ¥27,000
/// - 分类：投资 246,800 / 流动 86,450 / 固定 110,000 / 应收 12,400 / 负债 27,000
/// - 昨日净值 427,070 → 日变动 +1,580（+0.37%）
/// - 3 个月前 394,450 → 区间变动 +34,200（+8.7%）
/// - 1 年前 385,800 → 累计收益 +42,850
/// - 投资成本 225,400 → 投资盈亏 +21,400
@MainActor
enum PreviewSeeder {

    static let netWorth: Double = 428_650
    static let totalAssets: Double = 455_650
    static let totalLiabilities: Double = 27_000
    static let investmentCost: Double = 225_400

    static func seed(in context: ModelContext) throws {
        let accounts = makeAccounts()
        for account in accounts {
            context.insert(account)
        }
        for group in makeGroups() {
            context.insert(group)
        }
        for investmentAccount in makeInvestmentAccounts() {
            context.insert(investmentAccount)
        }
        for rule in makeRules() {
            context.insert(rule)
        }
        for record in makeRecords(accounts: accounts) {
            context.insert(record)
        }
        for snapshot in makeSnapshots() {
            context.insert(snapshot)
        }
        try context.save()
    }

    /// 供 SwiftUI Preview 使用的内存容器。
    static func previewContainer() -> ModelContainer {
        do {
            let container = try ModelContainerFactory.makeInMemory()
            try seed(in: container.mainContext)
            return container
        } catch {
            fatalError("无法创建预览数据：\(error)")
        }
    }

    // MARK: - Accounts

    static func makeAccounts() -> [AssetAccount] {
        [
            // 投资（成本合计 225,400 → 盈亏 21,400）
            AssetAccount(
                name: "贵州茅台", category: .investment, subType: .stock,
                ticker: "600519", symbolName: "chart.line.uptrend.xyaxis", brandHex: "#C0392B",
                balance: 68_400, costBasis: 62_000, shares: 40, dayChangePercent: 1.42,
                sortOrder: 0, investmentAccountName: "华泰证券"
            ),
            AssetAccount(
                name: "沪深300ETF", category: .investment, subType: .stock,
                ticker: "510300", symbolName: "chart.line.uptrend.xyaxis", brandHex: "#2980B9",
                balance: 54_200, costBasis: 50_000, shares: 12_600, dayChangePercent: 0.65,
                sortOrder: 1, investmentAccountName: "华泰证券"
            ),
            AssetAccount(
                name: "易方达蓝筹精选", category: .investment, subType: .fund,
                ticker: "110011", symbolName: "chart.pie.fill", brandHex: "#8E44AD",
                balance: 72_600, costBasis: 66_000, shares: 30_250, dayChangePercent: -0.38,
                sortOrder: 2, investmentAccountName: "蚂蚁财富"
            ),
            AssetAccount(
                name: "兴全趋势投资", category: .investment, subType: .fund,
                ticker: "163402", symbolName: "chart.pie.fill", brandHex: "#16A085",
                balance: 51_600, costBasis: 47_400, shares: 52_000, dayChangePercent: 0.84,
                sortOrder: 3, investmentAccountName: "华泰证券"
            ),

            // 流动资金
            AssetAccount(
                name: "招商银行储蓄卡", category: .liquid,
                institution: "招商银行", symbolName: "creditcard.fill", brandHex: "#E60012",
                balance: 42_500, sortOrder: 10
            ),
            AssetAccount(
                name: "支付宝·余额宝", category: .liquid,
                institution: "支付宝", symbolName: "yensign.circle.fill", brandHex: "#1677FF",
                balance: 23_800, sortOrder: 11
            ),
            AssetAccount(
                name: "微信零钱", category: .liquid,
                institution: "微信", symbolName: "message.fill", brandHex: "#07C160",
                balance: 8_650, sortOrder: 12
            ),
            AssetAccount(
                name: "工商银行工资卡", category: .liquid,
                institution: "工商银行", symbolName: "building.columns.fill", brandHex: "#C7000B",
                balance: 10_000, sortOrder: 13
            ),
            AssetAccount(
                name: "现金", category: .liquid,
                institution: "现金", symbolName: "banknote.fill", brandHex: "#8E8E93",
                balance: 1_500, sortOrder: 14
            ),

            // 固定资产
            AssetAccount(
                name: "自住房产份额", category: .fixed,
                institution: "房产", symbolName: "house.fill", brandHex: "#10B981",
                balance: 88_000, sortOrder: 20
            ),
            AssetAccount(
                name: "家用轿车", category: .fixed,
                institution: "汽车", symbolName: "car.fill", brandHex: "#059669",
                balance: 22_000, sortOrder: 21
            ),

            // 应收款
            AssetAccount(
                name: "借给朋友", category: .receivable,
                symbolName: "person.2.fill", brandHex: "#F59E0B",
                balance: 8_400, sortOrder: 30
            ),
            AssetAccount(
                name: "房租押金", category: .receivable,
                symbolName: "doc.text.fill", brandHex: "#D97706",
                balance: 4_000, sortOrder: 31
            ),

            // 负债
            AssetAccount(
                name: "招商银行信用卡", category: .liability,
                institution: "招商银行", symbolName: "creditcard.fill", brandHex: "#EF4444",
                balance: 12_000, sortOrder: 40
            ),
            AssetAccount(
                name: "房贷", category: .liability,
                institution: "房贷", symbolName: "house.fill", brandHex: "#DC2626",
                balance: 15_000, sortOrder: 41
            ),
        ]
    }

    // MARK: - Groups & rules

    static func makeInvestmentAccounts() -> [InvestmentAccount] {
        [
            InvestmentAccount(name: "华泰证券", sortOrder: 0),
            InvestmentAccount(name: "蚂蚁财富", sortOrder: 1),
            InvestmentAccount(name: "东方财富", sortOrder: 2),
        ]
    }

    static func makeGroups() -> [AssetGroup] {
        [
            AssetGroup(name: "家庭账户", colorHex: "#6C5CE7", sortOrder: 0),
            AssetGroup(name: "旅行基金", colorHex: "#10B981", sortOrder: 1),
            AssetGroup(name: "长期投资", colorHex: "#0A84FF", sortOrder: 2),
        ]
    }

    static func makeRules() -> [RecurringRule] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return [
            RecurringRule(
                title: "工资入账", amount: 18_000, category: .liquid,
                frequency: .monthly, dayOfMonth: 10,
                nextRunDate: calendar.date(byAdding: .day, value: 10, to: today) ?? today,
                accountName: "工商银行工资卡"
            ),
            RecurringRule(
                title: "房租", amount: -3_500, category: .liquid,
                frequency: .monthly, dayOfMonth: 5,
                nextRunDate: calendar.date(byAdding: .day, value: 5, to: today) ?? today,
                accountName: "招商银行储蓄卡"
            ),
            RecurringRule(
                title: "流媒体订阅", amount: -68, category: .liquid,
                frequency: .monthly, dayOfMonth: 20,
                nextRunDate: calendar.date(byAdding: .day, value: 20, to: today) ?? today,
                accountName: "微信零钱"
            ),
        ]
    }

    // MARK: - Records

    static func makeRecords(accounts: [AssetAccount]) -> [BalanceRecord] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: today) ?? today
        }
        guard let salary = accounts.first(where: { $0.name == "工商银行工资卡" }),
              let cmb = accounts.first(where: { $0.name == "招商银行储蓄卡" }),
              let wechat = accounts.first(where: { $0.name == "微信零钱" })
        else { return [] }

        return [
            BalanceRecord(
                account: salary, delta: 18_000, resultingBalance: salary.balance,
                type: .recurring, note: "工资入账", date: day(-3)
            ),
            BalanceRecord(
                account: cmb, delta: -3_500, resultingBalance: cmb.balance,
                type: .recurring, note: "房租", date: day(-5)
            ),
            BalanceRecord(
                account: cmb, delta: 2_500, resultingBalance: cmb.balance,
                type: .balanceUpdate, note: "月度结余", date: day(-2)
            ),
            BalanceRecord(
                account: wechat, delta: -68, resultingBalance: wechat.balance,
                type: .recurring, note: "流媒体订阅", date: day(-8)
            ),
        ]
    }

    // MARK: - Snapshots

    /// 一年份的每日净值曲线，锚点精确等于设计稿数字。
    static func makeSnapshots() -> [DailySnapshot] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let anchors = snapshotAnchors(calendar: calendar, today: today)
        let anchorOffsets = anchors.keys.sorted()
        guard let oldest = anchorOffsets.last else { return [] }

        var snapshots: [DailySnapshot] = []
        for offset in stride(from: oldest, through: 0, by: -1) {
            let value = netWorthValue(offset: offset, anchors: anchors, sortedOffsets: anchorOffsets)
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            snapshots.append(makeSnapshot(day: day, netWorth: value))
        }
        return snapshots
    }

    static func makeSnapshot(day: Date, netWorth: Double) -> DailySnapshot {
        let liabilities = totalLiabilities
        let assets = netWorth + liabilities
        let scale = totalAssets > 0 ? assets / totalAssets : 1
        let breakdown: [AssetCategory: Double] = [
            .investment: (246_800 * scale).rounded(),
            .liquid: (86_450 * scale).rounded(),
            .fixed: (110_000 * scale).rounded(),
            .receivable: (12_400 * scale).rounded(),
            .liability: liabilities,
        ]
        return DailySnapshot(
            day: day,
            netWorth: netWorth.rounded(),
            totalAssets: assets.rounded(),
            totalLiabilities: liabilities,
            breakdown: breakdown
        )
    }

    /// key = 距今天数，value = 当日净值。
    static func snapshotAnchors(calendar: Calendar, today: Date) -> [Int: Double] {
        var anchors: [Int: Double] = [
            0: netWorth,          // 今天 428,650
            1: 427_070,           // 昨天 427,070 → +1,580 / +0.37%
            90: 394_450,          // 3M 前 → +34,200 / +8.7%
            365: 385_800,         // 1Y 前 → 累计 +42,850
        ]
        let startOfMonth = calendar.dateInterval(of: .month, for: today)?.start ?? today
        let monthOffset = calendar.dateComponents([.day], from: startOfMonth, to: today).day ?? 0
        if monthOffset > 1 {
            anchors[monthOffset] = 415_850  // 本月净流入 +12,800
        }
        return anchors
    }

    static func netWorthValue(offset: Int, anchors: [Int: Double], sortedOffsets: [Int]) -> Double {
        if let exact = anchors[offset] { return exact }
        guard let olderOffset = sortedOffsets.first(where: { $0 > offset }),
              let newerOffset = sortedOffsets.last(where: { $0 < offset }),
              let olderValue = anchors[olderOffset],
              let newerValue = anchors[newerOffset],
              olderOffset > newerOffset
        else { return netWorth }

        let span = Double(olderOffset - newerOffset)
        let t = span > 0 ? Double(offset - newerOffset) / span : 0
        let smooth = t * t * (3 - 2 * t)
        let base = newerValue + (olderValue - newerValue) * smooth
        let damping = sin(Double.pi * t)
        let amplitude = min(abs(olderValue - newerValue) * 0.08, 600)
        let noise = sin(Double(offset) * 0.83) * amplitude * damping
        return max(base + noise, 1)
    }
}

/// 旧版没有演示标记。以同批写入的一年期历史和三个净值锚点识别，
/// 不按账户名清库。删除锚点后再次启动不会重复迁移。
@MainActor
enum LegacyDemoCleanup {
    static func run(in context: ModelContext) throws {
        let anchors = try context.fetch(FetchDescriptor<DailySnapshot>(
            predicate: #Predicate { $0.netWorth == 385800.0 && $0.totalLiabilities == 27000.0 }
        ))
        guard !anchors.isEmpty else { return }
        let snapshots = try context.fetch(FetchDescriptor<DailySnapshot>())
        for anchor in anchors {
            func sameBatch(_ date: Date) -> Bool {
                abs(date.timeIntervalSince(anchor.createdAt)) < 5
            }
            let batch = snapshots.filter { sameBatch($0.createdAt) }
            let calendar = Calendar.current
            guard batch.count >= 365,
                  let start = calendar.date(byAdding: .day, value: 365, to: anchor.day),
                  let quarter = calendar.date(byAdding: .day, value: 275, to: anchor.day),
                  let yesterday = calendar.date(byAdding: .day, value: 364, to: anchor.day),
                  batch.contains(where: { $0.netWorth == 394450 && $0.day == quarter }),
                  batch.contains(where: { $0.netWorth == 427070 && $0.day == yesterday })
            else { continue }

            let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
            let records = try context.fetch(FetchDescriptor<BalanceRecord>())
            let groups = try context.fetch(FetchDescriptor<AssetGroup>())
            let brokers = try context.fetch(FetchDescriptor<InvestmentAccount>())
            let rules = try context.fetch(FetchDescriptor<RecurringRule>())
            let templates = PreviewSeeder.makeAccounts()
            let demoRules = PreviewSeeder.makeRules()
            let demoGroups = PreviewSeeder.makeGroups()
            let demoBrokers = PreviewSeeder.makeInvestmentAccounts()
            let demoRecords = PreviewSeeder.makeRecords(accounts: templates)

            var removed = Set<UUID>()
            for account in accounts where sameBatch(account.createdAt) {
                guard let sample = templates.first(where: {
                    $0.name == account.name && $0.categoryRaw == account.categoryRaw &&
                    $0.sortOrder == account.sortOrder && $0.ticker == account.ticker &&
                    $0.institution == account.institution && $0.shares == account.shares &&
                    $0.symbolName == account.symbolName && $0.brandHex == account.brandHex &&
                    $0.costBasis == account.costBasis && $0.subTypeRaw == account.subTypeRaw &&
                    $0.investmentAccountName == account.investmentAccountName
                }), account.note.isEmpty, account.groupName.isEmpty else { continue }

                // 行情刷新和预置规则会改余额。保留有手动流水或转账的账户。
                let history = records.filter { $0.accountID == account.id }
                var expected = sample.balance
                var hasUserRecord = false
                for row in history {
                    if row.date < start, demoRecords.contains(where: {
                        $0.accountName == row.accountName && $0.note == row.note &&
                        $0.delta == row.delta && $0.resultingBalance == row.resultingBalance &&
                        $0.recordTypeRaw == row.recordTypeRaw
                    }) { continue }
                    if row.recordType == .recurring, demoRules.contains(where: {
                        $0.accountName == account.name && $0.title == row.note && $0.amount == row.delta
                    }) {
                        expected += row.delta
                    } else {
                        hasUserRecord = true
                    }
                }
                guard !hasUserRecord, account.category == .investment || account.balance == expected
                else { continue }
                removed.insert(account.id)
                for row in history { context.delete(row) }
                context.delete(account)
            }

            let kept = accounts.filter { !removed.contains($0.id) }
            for group in groups where sameBatch(group.createdAt) {
                if demoGroups.contains(where: {
                    $0.name == group.name && $0.colorHex == group.colorHex && $0.sortOrder == group.sortOrder
                }), !kept.contains(where: { $0.groupName == group.name }) {
                    context.delete(group)
                }
            }
            for broker in brokers where sameBatch(broker.createdAt) {
                if demoBrokers.contains(where: {
                    $0.name == broker.name && $0.sortOrder == broker.sortOrder
                }), !kept.contains(where: { $0.investmentAccountName == broker.name }) {
                    context.delete(broker)
                }
            }
            for rule in rules where sameBatch(rule.createdAt) {
                if demoRules.contains(where: {
                    $0.title == rule.title && $0.amount == rule.amount && $0.accountName == rule.accountName &&
                    $0.frequencyRaw == rule.frequencyRaw && $0.dayOfMonth == rule.dayOfMonth &&
                    $0.categoryRaw == rule.categoryRaw && $0.note == rule.note
                }) {
                    context.delete(rule)
                }
            }
            for snapshot in snapshots {
                let values = snapshot.breakdown
                let demoHistory = sameBatch(snapshot.createdAt) && snapshot.day >= anchor.day &&
                    snapshot.day < start &&
                    snapshot.totalLiabilities == PreviewSeeder.totalLiabilities
                let demoBalance = snapshot.day >= start &&
                    values[.fixed] == 110000 && values[.receivable] == 12400 &&
                    snapshot.totalLiabilities == PreviewSeeder.totalLiabilities &&
                    (kept.isEmpty || snapshot.netWorth == PreviewSeeder.netWorth)
                if demoHistory || demoBalance { context.delete(snapshot) }
            }
            try context.save()
            return
        }
    }
}
