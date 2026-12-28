import SwiftUI

// MARK: - AssetCategory

/// 资产大类。原始值会持久化到 SwiftData，禁止随意改名。
enum AssetCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case investment
    case liquid
    case fixed
    case receivable
    case liability

    var id: String { rawValue }

    var title: String {
        switch self {
        case .investment: "投资"
        case .liquid: "流动资金"
        case .fixed: "固定资产"
        case .receivable: "应收款"
        case .liability: "负债"
        }
    }

    /// 首页卡片和资产分配页使用等长的分类名称。
    var overviewTitle: String {
        switch self {
        case .investment: "投资理财"
        case .liquid, .fixed: title
        case .receivable: "待收款项"
        case .liability: "待还款项"
        }
    }

    var subtitle: String {
        switch self {
        case .investment: "股票 · 基金 · 理财"
        case .liquid: "银行卡 · 支付宝 · 微信"
        case .fixed: "房产 · 汽车 · 实体资产"
        case .receivable: "借出 · 押金 · 待收账款"
        case .liability: "信用卡 · 房贷 · 欠款"
        }
    }

    /// 首页左侧比例色带的顺序即 `allCases` 顺序。
    var symbolName: String {
        switch self {
        case .investment: "chart.line.uptrend.xyaxis"
        case .liquid: "banknote.fill"
        case .fixed: "house.fill"
        case .receivable: "hand.raised.fill"
        case .liability: "creditcard.fill"
        }
    }

    var isLiability: Bool { self == .liability }

    /// 写入账户和 CSV 导入记录的品牌色，保持旧版取值。
    var defaultBrandHex: String {
        switch self {
        case .investment: "#556DEA"
        case .liquid: "#FD8D6A"
        case .fixed: "#E6DAAE"
        case .receivable: "#F4F5EB"
        case .liability: "#A99E8E"
        }
    }

    /// 新建分组沿用原五色顺序，独立于可选主题。
    private static let groupColors = [
        AssetCategory.investment, .liquid, .fixed, .receivable, .liability
    ].map(\.defaultBrandHex)

    static func groupColorHex(at index: Int) -> String {
        groupColors[index % groupColors.count]
    }
}

// MARK: - InvestmentSubType

enum InvestmentSubType: String, CaseIterable, Codable, Sendable, Identifiable {
    case stock
    case fund
    case bond
    case wealth
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stock: "股票"
        case .fund: "基金"
        case .bond: "债券"
        case .wealth: "理财"
        case .other: "其他"
        }
    }
}

/// 投资页分段筛选。
enum InvestmentFilter: String, CaseIterable, Sendable, Identifiable {
    case all
    case stock
    case fund

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .stock: "股票"
        case .fund: "基金"
        }
    }

    func matches(_ account: AssetAccount) -> Bool {
        switch self {
        case .all: true
        case .stock: account.subType == .stock
        case .fund: account.subType == .fund
        }
    }
}

// MARK: - RecordType

enum RecordType: String, Codable, Sendable {
    case balanceUpdate
    case transfer
    case recurring
    case adjustment

    var title: String {
        switch self {
        case .balanceUpdate: "余额更新"
        case .transfer: "账户转账"
        case .recurring: "自动记账"
        case .adjustment: "余额调整"
        }
    }
}

// MARK: - TrendRange

enum TrendRange: String, CaseIterable, Codable, Sendable, Identifiable {
    case month1
    case month3
    case month6
    case year1
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .month1: "1M"
        case .month3: "3M"
        case .month6: "6M"
        case .year1: "1Y"
        case .all: "ALL"
        }
    }

    /// 需要保留的天数；`nil` 表示全部历史。
    var days: Int? {
        switch self {
        case .month1: 30
        case .month3: 90
        case .month6: 180
        case .year1: 365
        case .all: nil
        }
    }
}

// MARK: - Appearance & accent

enum AppearanceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum AppFontSize: String, CaseIterable, Sendable {
    case system, small, standard, large, extraLarge

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .small: "小"
        case .standard: "标准"
        case .large: "大"
        case .extraLarge: "特大"
        }
    }

    func resolved(system: DynamicTypeSize) -> DynamicTypeSize {
        switch self {
        case .system: system
        case .small: .small
        case .standard: .large
        case .large: .xLarge
        case .extraLarge: .xxxLarge
        }
    }
}

enum AccentTheme: String, CaseIterable, Codable, Sendable, Identifiable {
    case graphite
    // 保留旧设置的存储键。
    case iris = "purple"
    case coral = "orange"
    case sand = "green"
    case ivory = "blue"
    case taupe = "pink"

    var id: String { rawValue }

    static func stored(_ raw: String?) -> AccentTheme {
        raw.flatMap(AccentTheme.init(rawValue:)) ?? .graphite
    }

    var title: String {
        switch self {
        case .graphite: "石墨灰"
        case .iris: "鸢尾蓝"
        case .coral: "珊瑚橙"
        case .sand: "浅沙金"
        case .ivory: "象牙白"
        case .taupe: "暖灰褐"
        }
    }

    var swatch: Color {
        switch self {
        case .graphite: Color(light: 0x252628, dark: 0xE5E5E6)
        case .iris: Color(hex: 0x556DEA)
        case .coral: Color(hex: 0xFD8D6A)
        case .sand: Color(hex: 0xE6DAAE)
        case .ivory: Color(hex: 0xF4F5EB)
        case .taupe: Color(hex: 0xA99E8E)
        }
    }

    var onAccent: Color {
        self == .graphite ? Color(light: 0xFFFFFF, dark: 0x1B1C1E) : .white
    }

    // 旧主题继续使用原有的按钮配色。
    var color: Color {
        switch self {
        case .graphite, .iris: swatch
        case .coral: Color(hex: 0xAF4930)
        case .sand: Color(hex: 0x806629)
        case .ivory: Color(hex: 0x63694B)
        case .taupe: Color(hex: 0x726557)
        }
    }
}

// MARK: - Recurring

enum RecurringFrequency: String, CaseIterable, Codable, Sendable, Identifiable {
    case monthly
    case weekly
    case yearly
    case daily

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monthly: "每月"
        case .weekly: "每周"
        case .yearly: "每年"
        case .daily: "每天"
        }
    }
}

// MARK: - Settings keys

enum SettingsKey {
    static let appearanceMode = "puro.appearanceMode"
    static let accentTheme = "puro.accentTheme"
    static let fontSize = "puro.fontSize"
    static let amountsHidden = "puro.amountsHidden"
    static let currencyCode = "puro.currencyCode"
    static let privacyLockEnabled = "puro.privacyLockEnabled"
    static let redUpGreenDown = "puro.redUpGreenDown"
}
