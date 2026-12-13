import Foundation

/// 预置机构：图标与品牌色，用于流动资金账户的机构选择。
struct InstitutionPreset: Identifiable, Hashable, Sendable {
    let name: String
    let symbolName: String
    let brandHex: String

    var id: String { name }
}

enum InstitutionCatalog {
    static let presets: [InstitutionPreset] = [
        InstitutionPreset(name: "招商银行", symbolName: "building.columns.fill", brandHex: "#E60012"),
        InstitutionPreset(name: "工商银行", symbolName: "building.columns.fill", brandHex: "#C7000B"),
        InstitutionPreset(name: "建设银行", symbolName: "building.columns.fill", brandHex: "#0066B3"),
        InstitutionPreset(name: "农业银行", symbolName: "building.columns.fill", brandHex: "#00965E"),
        InstitutionPreset(name: "中国银行", symbolName: "building.columns.fill", brandHex: "#B01F24"),
        InstitutionPreset(name: "交通银行", symbolName: "building.columns.fill", brandHex: "#005BAC"),
        InstitutionPreset(name: "邮储银行", symbolName: "building.columns.fill", brandHex: "#009944"),
        InstitutionPreset(name: "支付宝", symbolName: "yensign.circle.fill", brandHex: "#1677FF"),
        InstitutionPreset(name: "微信零钱", symbolName: "message.fill", brandHex: "#07C160"),
        InstitutionPreset(name: "云闪付", symbolName: "wave.3.right.circle.fill", brandHex: "#E60012"),
        InstitutionPreset(name: "证券账户", symbolName: "chart.line.uptrend.xyaxis", brandHex: "#6C5CE7"),
        InstitutionPreset(name: "现金", symbolName: "banknote.fill", brandHex: "#8E8E93"),
        InstitutionPreset(name: "其他", symbolName: "creditcard.fill", brandHex: "#8E8E93"),
    ]

    static func preset(named name: String) -> InstitutionPreset? {
        presets.first { $0.name == name }
    }

    static let fallback = InstitutionPreset(
        name: "",
        symbolName: "building.columns.fill",
        brandHex: "#8E8E93"
    )
}
