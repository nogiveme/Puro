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

    var palette: AccentTheme {
        switch self {
        case .investment: .iris
        case .liquid: .coral
        case .fixed: .sand
        case .receivable: .ivory
        case .liability: .taupe
        }
    }

    var tint: Color { palette.swatch }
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

enum AccentTheme: String, CaseIterable, Codable, Sendable, Identifiable {
    // 保留旧设置的存储键。
    case iris = "purple"
    case coral = "orange"
    case sand = "green"
    case ivory = "blue"
    case taupe = "pink"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iris: "鸢尾蓝"
        case .coral: "珊瑚橙"
        case .sand: "浅沙金"
        case .ivory: "象牙白"
        case .taupe: "暖灰褐"
        }
    }

    var hex: String {
        switch self {
        case .iris: "#556DEA"
        case .coral: "#FD8D6A"
        case .sand: "#E6DAAE"
        case .ivory: "#F4F5EB"
        case .taupe: "#A99E8E"
        }
    }

    var swatch: Color { Color(hexString: hex) }

    // 浅色样本用于色块，文字与白字按钮使用同色系深色。
    var color: Color {
        switch self {
        case .iris: swatch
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
    static let amountsHidden = "puro.amountsHidden"
    static let currencyCode = "puro.currencyCode"
    static let privacyLockEnabled = "puro.privacyLockEnabled"
    static let redUpGreenDown = "puro.redUpGreenDown"
}
