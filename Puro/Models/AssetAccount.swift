import Foundation
import SwiftData

/// 一个资产账户或投资持仓。
///
/// 所有属性带默认值、无唯一约束，以便 Phase 5 平滑切换到 CloudKit 容器。
@Model
final class AssetAccount {
    var id: UUID = UUID()
    var name: String = ""
    var investmentAlias: String?
    var categoryRaw: String = AssetCategory.liquid.rawValue
    var subTypeRaw: String = InvestmentSubType.other.rawValue
    var ticker: String = ""
    var institution: String = ""
    var symbolName: String = "building.columns.fill"
    var brandHex: String = "#8E8E93"
    /// 负债账户存正数，语义上表示"欠款金额"。
    var balance: Double = 0
    var costBasis: Double = 0
    var shares: Double = 0
    var dayChangePercent: Double = 0
    var sortOrder: Int = 0
    var isArchived: Bool = false
    var note: String = ""
    var groupName: String = ""
    var groupID: UUID?
    var customCategoryID: UUID?
    var fixedTypeName: String?
    var fixedPurchasePrice: Double?
    var fixedPurchaseDate: Date?
    var counterparty: String?
    var occurrenceDate: Date?
    var dueDate: Date?
    var dueDayOfMonth: Int?
    var obligationKind: String?
    var disposedAt: Date?
    /// 卡面引用和模型索引分开维护。账本不包含图像或向量。
    var artworkID: String?
    var productID: String?
    var cardSource: String?
    /// 投资账户名称；空字符串表示默认账户。
    var investmentAccountName: String = ""
    /// 旧数据保留名称。用户核对归属后，持仓及券商现金使用相同的券商 ID。
    var investmentAccountID: UUID?
    var holdingCheckedAt: Date?
    var quoteFetchedAt: Date?
    /// 旧版 0 成本没有足够信息判定盈亏。
    var costStatusRaw: String = ""
    var isExchangeTradedFund: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        name: String,
        category: AssetCategory,
        subType: InvestmentSubType = .other,
        ticker: String = "",
        institution: String = "",
        symbolName: String = "building.columns.fill",
        brandHex: String = "#8E8E93",
        balance: Double = 0,
        costBasis: Double = 0,
        shares: Double = 0,
        dayChangePercent: Double = 0,
        sortOrder: Int = 0,
        note: String = "",
        groupName: String = "",
        investmentAccountName: String = "",
        isArchived: Bool = false
    ) {
        self.id = UUID()
        self.name = name
        self.categoryRaw = category.rawValue
        self.subTypeRaw = subType.rawValue
        self.ticker = ticker
        self.institution = institution
        self.symbolName = symbolName
        self.brandHex = brandHex
        self.balance = balance
        self.costBasis = costBasis
        self.shares = shares
        self.dayChangePercent = dayChangePercent
        self.sortOrder = sortOrder
        self.note = note
        self.groupName = groupName
        self.investmentAccountName = investmentAccountName
        self.isArchived = isArchived
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

extension AssetAccount {
    var category: AssetCategory {
        AssetCategory(rawValue: categoryRaw) ?? .liquid
    }

    var subType: InvestmentSubType {
        if category == .investment && HoldingsMarket.isETFFeeder(name) { return .fund }
        return InvestmentSubType(rawValue: subTypeRaw) ?? .other
    }

    var holdingDisplayName: String {
        if let alias = investmentAlias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty {
            return alias
        }
        if !name.isEmpty { return name }
        return ticker.isEmpty ? subType.title : ticker
    }

    var hasKnownCost: Bool {
        costStatusRaw.isEmpty ? costBasis > 0 : costStatusRaw == "known" || costStatusRaw == "estimated"
    }

    var usesExchangeQuotes: Bool {
        guard !HoldingsMarket.isETFFeeder(name) else { return false }
        return subType == .stock || isExchangeTradedFund ||
        (subType == .fund && name.localizedCaseInsensitiveContains("ETF") && HoldingsMarket.isETF(ticker))
    }

    var quoteKey: String {
        usesExchangeQuotes ? "stock." + MarketSymbol(ticker: ticker).tencentSymbol : "fund." + ticker
    }

    /// 以持仓成本为基准。未补成本时不推算盈亏率。
    var holdingReturnPercent: Double? {
        guard hasKnownCost, costBasis > 0 else { return nil }
        return profitLoss / costBasis * 100
    }

    var profitLoss: Double {
        balance - costBasis
    }

    var displaySubtitle: String {
        if category == .investment {
            return ticker.isEmpty ? subType.title : "\(ticker) · \(subType.title)"
        }
        return institution.isEmpty ? category.subtitle : institution
    }
}
