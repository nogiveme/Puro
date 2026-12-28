import Foundation
import SwiftData

// MARK: - Summary

struct CategoryShare: Identifiable, Sendable {
    let category: AssetCategory
    let total: Double
    /// 以总资产为分母（负债也按总资产计算，与设计稿一致）。
    let share: Double

    var customCategoryID: UUID?
    var customTitle: String?
    var customSymbol: String?
    var paletteIndex: Int = 0

    var id: String { customCategoryID.map(GroupScope.customKey) ?? category.rawValue }
    var title: String { customTitle ?? category.overviewTitle }
    var colors: AssetColors { customCategoryID == nil ? category.colors : .portfolio(at: paletteIndex) }
    var route: Route { customCategoryID.map(Route.customCategory) ?? .category(category) }
}

struct PortfolioSummary: Sendable {
    var totalAssets: Double = 0
    var totalLiabilities: Double = 0
    var netWorth: Double = 0
    var dayChange: Double = 0
    var dayChangePercent: Double = 0
    var investmentProfitLoss: Double = 0
    var investmentCost: Double = 0
    var unknownCostCount = 0
    var shares: [CategoryShare] = []

    func total(for category: AssetCategory) -> Double {
        shares.first { $0.id == category.rawValue }?.total ?? 0
    }

    func share(for category: AssetCategory) -> Double {
        shares.first { $0.id == category.rawValue }?.share ?? 0
    }
}

// MARK: - Errors

enum LedgerError: LocalizedError, Equatable {
    case invalidAmount
    case sameAccount
    case insufficientFunds
    case excessRepayment

    var errorDescription: String? {
        switch self {
        case .invalidAmount: "请输入大于 0 的金额"
        case .sameAccount: "转出与转入账户不能相同"
        case .insufficientFunds: "账户余额不足"
        case .excessRepayment: "还款超过待还金额，请先核对欠款"
        }
    }
}

// MARK: - Engine

/// 所有 SwiftData 读写都固定在 MainActor，Swift 6 下不跨线程传递 `@Model`。
@MainActor
enum LedgerEngine {

    static func categoryBalances(from accounts: [AssetAccount]) -> [String: Double] {
        var values = Dictionary(uniqueKeysWithValues: AssetCategory.allCases.map { ($0.rawValue, 0.0) })
        for account in accounts where !account.isArchived {
            values[account.categoryKey, default: 0] += account.balance
        }
        return values
    }

    static func totals(from accounts: [AssetAccount]) -> [AssetCategory: Double] {
        let balances = categoryBalances(from: accounts)
        return Dictionary(uniqueKeysWithValues: AssetCategory.allCases.map { ($0, balances[$0.rawValue] ?? 0) })
    }

    static func summary(
        accounts: [AssetAccount], snapshots: [DailySnapshot], customCategories: [CustomAssetCategory] = []
    ) -> PortfolioSummary {
        let totals = categoryBalances(from: accounts)
        let assets = totals.reduce(0.0) { $1.key == AssetCategory.liability.rawValue ? $0 : $0 + $1.value }
        let liabilities = totals[AssetCategory.liability.rawValue] ?? 0

        var summary = PortfolioSummary()
        summary.totalAssets = assets
        summary.totalLiabilities = liabilities
        summary.netWorth = assets - liabilities
        func share(_ category: AssetCategory, custom: UUID? = nil) -> CategoryShare {
            let key = custom.map(GroupScope.customKey) ?? category.rawValue
            let total = totals[key] ?? 0
            return CategoryShare(category: category, total: total, share: assets > 0 ? total / assets : 0,
                                 customCategoryID: custom)
        }
        summary.shares = AssetCategory.allCases.filter { !$0.isLiability }.map { share($0) }
        let ordered = customCategories.sorted {
            $0.sortOrder == $1.sortOrder ? $0.id.uuidString < $1.id.uuidString : $0.sortOrder < $1.sortOrder
        }
        var seen = Set<UUID>()
        func appendCustom(id: UUID, name: String, symbol: String) {
            guard seen.insert(id).inserted else { return }
            var row = share(.fixed, custom: id)
            row.customTitle = name
            row.customSymbol = symbol
            row.paletteIndex = seen.count % AssetCategory.allCases.count
            summary.shares.append(row)
        }
        for category in ordered where !category.isArchived {
            appendCustom(id: category.id, name: category.name, symbol: category.symbolName)
        }
        // iCloud 可能先同步明细，再同步分类定义。保留原键和金额，不挤入固定资产。
        for account in accounts where !account.isArchived && account.category == .fixed {
            if let id = account.customCategoryID {
                appendCustom(id: id, name: "待同步分类", symbol: "icloud")
            }
        }
        summary.shares.append(share(.liability))
        let investments = accounts.filter { !$0.isArchived && $0.category == .investment }
        let known = investments.filter(\.hasKnownCost)
        summary.unknownCostCount = investments.count - known.count
        summary.investmentCost = known.reduce(0) { $0 + $1.costBasis }
        summary.investmentProfitLoss = known.reduce(0) { $0 + $1.profitLoss }

        let sorted = snapshots.sorted { $0.day < $1.day }
        if let latest = sorted.last,
           let previous = sorted.last(where: { $0.day < latest.day }) {
            summary.dayChange = latest.netWorth - previous.netWorth
            summary.dayChangePercent = previous.netWorth != 0
                ? summary.dayChange / previous.netWorth * 100
                : 0
        }
        return summary
    }

    // MARK: Writes

    /// 更新单账户余额并落一条流水，随后刷新今日快照。
    static func updateBalance(
        account: AssetAccount,
        to newBalance: Double,
        note: String,
        context: ModelContext,
        date: Date = Date()
    ) throws {
        let delta = newBalance - account.balance
        guard newBalance.isFinite, newBalance >= 0 else { throw LedgerError.invalidAmount }
        if abs(delta) <= 0.004 {
            // 用户主动核对绝对余额时，即使差额为零也标记已校准，避免撤销旧单时误加钱。
            let linked = try context.fetch(FetchDescriptor<CapturePosting>()).contains {
                $0.accountID == account.id && $0.reversedAt == nil && $0.appliedCents != 0
            }
            guard linked, delta == 0 else { return }
        }

        account.balance = newBalance
        account.updatedAt = date
        let record = BalanceRecord(
            account: account,
            delta: delta,
            resultingBalance: newBalance,
            type: .balanceUpdate,
            note: note,
            date: date
        )
        context.insert(record)
        try context.save()
        try SnapshotService.capture(day: date, context: context)
    }

    /// 复式转账：资产↔资产净值不变；偿还负债时资产与负债同时减少。
    static func transfer(
        from: AssetAccount,
        to: AssetAccount,
        amount: Double,
        note: String,
        context: ModelContext,
        date: Date = Date()
    ) throws {
        guard amount > 0.004 else { throw LedgerError.invalidAmount }
        guard from.id != to.id else { throw LedgerError.sameAccount }
        guard !to.category.isLiability || amount <= to.balance + 0.004 else {
            throw LedgerError.excessRepayment
        }
        if !from.category.isLiability && from.balance + 0.004 < amount {
            throw LedgerError.insufficientFunds
        }

        let groupID = UUID()
        let fromDelta = from.category.isLiability ? amount : -amount
        let toDelta = to.category.isLiability ? -amount : amount

        from.balance += fromDelta
        to.balance += toDelta
        from.updatedAt = date
        to.updatedAt = date

        context.insert(
            BalanceRecord(
                account: from,
                delta: fromDelta,
                resultingBalance: from.balance,
                type: .transfer,
                note: note,
                date: date,
                transferGroupID: groupID,
                counterparty: to
            )
        )
        context.insert(
            BalanceRecord(
                account: to,
                delta: toDelta,
                resultingBalance: to.balance,
                type: .transfer,
                note: note,
                date: date,
                transferGroupID: groupID,
                counterparty: from
            )
        )
        try context.save()
        try SnapshotService.capture(day: date, context: context)
    }

    // MARK: - Account lifecycle

    /// 新建账户：写入初始余额调整流水并刷新今日快照。
    static func createAccount(
        _ account: AssetAccount,
        context: ModelContext,
        date: Date = Date()
    ) throws {
        context.insert(account)
        if abs(account.balance) > 0.004 {
            context.insert(
                BalanceRecord(
                    account: account,
                    delta: account.balance,
                    resultingBalance: account.balance,
                    type: .adjustment,
                    note: "初始余额",
                    date: date
                )
            )
        }
        try context.save()
        try SnapshotService.capture(day: date, context: context)
    }

    /// 批量新建（CSV 导入）：一次性保存，并只刷新一次今日快照。
    static func createAccounts(
        _ accounts: [AssetAccount],
        context: ModelContext,
        date: Date = Date()
    ) throws {
        guard !accounts.isEmpty else { return }
        for account in accounts {
            context.insert(account)
            if abs(account.balance) > 0.004 {
                context.insert(
                    BalanceRecord(
                        account: account,
                        delta: account.balance,
                        resultingBalance: account.balance,
                        type: .adjustment,
                        note: "CSV 导入",
                        date: date
                    )
                )
            }
        }
        try context.save()
        try SnapshotService.capture(day: date, context: context)
    }

    /// 编辑账户资料与余额；只有余额变化才写流水并刷新快照。
    static func updateAccount(
        account: AssetAccount,
        name: String,
        institution: String,
        ticker: String,
        subType: InvestmentSubType,
        costBasis: Double,
        shares: Double,
        newBalance: Double,
        note: String,
        context: ModelContext,
        date: Date = Date(),
        groupName: String = "",
        investmentAccountName: String = ""
    ) throws {
        guard newBalance >= 0, costBasis >= 0, shares >= 0 else {
            throw LedgerError.invalidAmount
        }

        if account.institution != institution {
            try endBindings(for: account, at: date, context: context)
        }
        account.name = name
        account.institution = institution
        account.ticker = ticker
        account.subTypeRaw = subType.rawValue
        account.costBasis = costBasis
        account.shares = shares
        account.groupName = groupName
        account.investmentAccountName = investmentAccountName
        account.updatedAt = date

        let delta = newBalance - account.balance
        if abs(delta) > 0.004 {
            account.balance = newBalance
            context.insert(
                BalanceRecord(
                    account: account,
                    delta: delta,
                    resultingBalance: newBalance,
                    type: .balanceUpdate,
                    note: note,
                    date: date
                )
            )
            try context.save()
            try SnapshotService.capture(day: date, context: context)
        } else {
            try context.save()
        }
    }

    /// 归档：从当前净资产里移除，历史快照保持不变。
    static func archive(
        account: AssetAccount,
        context: ModelContext,
        date: Date = Date()
    ) throws {
        try endBindings(for: account, at: date, context: context)
        for rule in try context.fetch(FetchDescriptor<RecurringRule>()) where rule.accountID == account.id {
            rule.isEnabled = false
        }
        account.isArchived = true
        account.updatedAt = date
        try context.save()
        try SnapshotService.capture(day: date, context: context)
    }

    private static func endBindings(for account: AssetAccount, at date: Date, context: ModelContext) throws {
        for binding in try context.fetch(FetchDescriptor<CaptureBinding>())
        where binding.accountID == account.id && binding.endedAt == nil {
            binding.endedAt = date
        }
    }

    static func unarchive(
        account: AssetAccount,
        context: ModelContext,
        date: Date = Date()
    ) throws {
        account.isArchived = false
        account.updatedAt = date
        try context.save()
        try SnapshotService.capture(day: date, context: context)
    }

    // MARK: - Quotes

    /// 把行情写回持仓：市值 = 现价 × 份额，涨跌幅同步更新，最后刷新今日快照。
    static func applyQuotes(
        _ quotes: [String: QuoteResult],
        to accounts: [AssetAccount],
        context: ModelContext,
        date: Date = Date()
    ) throws {
        var balanceChanged = false
        for account in accounts {
            guard !account.isArchived, account.category == .investment,
                  let quote = quotes[account.quoteKey] ?? quotes[account.ticker],
                  quote.price.isFinite, quote.price > 0,
                  quote.updatedAt >= (account.quoteFetchedAt ?? .distantPast),
                  quote.updatedAt >= (account.holdingCheckedAt ?? .distantPast)
            else { continue }

            account.quoteFetchedAt = quote.updatedAt
            account.dayChangePercent = quote.changePercent
            account.updatedAt = date

            if account.shares > 0, quote.price > 0 {
                let newBalance = (quote.price * account.shares * 100).rounded() / 100
                if abs(newBalance - account.balance) > 0.004 {
                    account.balance = newBalance
                    balanceChanged = true
                }
            }
        }
        try context.save()
        if balanceChanged {
            try SnapshotService.capture(day: date, context: context)
        }
    }
}
