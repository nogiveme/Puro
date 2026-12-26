import Foundation

/// 预置机构：图标与品牌色，用于流动资金账户的机构选择。
struct InstitutionPreset: Identifiable, Hashable, Sendable {
    let name: String
    let symbolName: String
    let brandHex: String
    let logoAsset: String?

    var id: String { name }
}

enum InstitutionCatalog {
    static let presets: [InstitutionPreset] = [
        InstitutionPreset(name: "招商银行", symbolName: "building.columns.fill", brandHex: "#E60012", logoAsset: "InstitutionCMB"),
        InstitutionPreset(name: "工商银行", symbolName: "building.columns.fill", brandHex: "#C7000B", logoAsset: "InstitutionICBC"),
        InstitutionPreset(name: "建设银行", symbolName: "building.columns.fill", brandHex: "#0066B3", logoAsset: "InstitutionCCB"),
        InstitutionPreset(name: "农业银行", symbolName: "building.columns.fill", brandHex: "#00965E", logoAsset: "InstitutionABC"),
        InstitutionPreset(name: "中国银行", symbolName: "building.columns.fill", brandHex: "#B01F24", logoAsset: "InstitutionBOC"),
        InstitutionPreset(name: "交通银行", symbolName: "building.columns.fill", brandHex: "#005BAC", logoAsset: "InstitutionBOCOM"),
        InstitutionPreset(name: "邮储银行", symbolName: "building.columns.fill", brandHex: "#009944", logoAsset: "InstitutionPSBC"),
        InstitutionPreset(name: "支付宝", symbolName: "yensign.circle.fill", brandHex: "#1677FF", logoAsset: "InstitutionAlipay"),
        InstitutionPreset(name: "微信零钱", symbolName: "message.fill", brandHex: "#07C160", logoAsset: "InstitutionWeChatPay"),
        InstitutionPreset(name: "云闪付", symbolName: "wave.3.right.circle.fill", brandHex: "#E60012", logoAsset: "InstitutionUnionPay"),
        InstitutionPreset(name: "证券账户", symbolName: "chart.line.uptrend.xyaxis", brandHex: "#556DEA", logoAsset: nil),
        InstitutionPreset(name: "现金", symbolName: "banknote.fill", brandHex: "#8E8E93", logoAsset: nil),
        InstitutionPreset(name: "其他", symbolName: "creditcard.fill", brandHex: "#8E8E93", logoAsset: nil),
    ]

    static func preset(named name: String) -> InstitutionPreset? {
        presets.first { $0.name == name }
    }

    /// 旧账本中微信可能使用简称。只在展示图标时匹配，不修改机构名称。
    static func logoAsset(for name: String) -> String? {
        let key = name == "微信" || name == "微信支付" ? "微信零钱" : name
        return preset(named: key)?.logoAsset
    }

    static let fallback = InstitutionPreset(
        name: "",
        symbolName: "building.columns.fill",
        brandHex: "#8E8E93",
        logoAsset: nil
    )
}
