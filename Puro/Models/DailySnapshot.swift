import Foundation
import SwiftData

/// 每日净值快照。`day` 始终是当天零点。
@Model
final class DailySnapshot {
    var day: Date = Date()
    var netWorth: Double = 0
    // 旧快照和断档补值没有日内观测。netWorth 始终是最新收盘值。
    var openingWorth: Double?
    var highestWorth: Double?
    var lowestWorth: Double?
    var openingBreakdownJSON: String?
    var totalAssets: Double = 0
    var totalLiabilities: Double = 0
    /// `[AssetCategory.rawValue: 金额]` 的 JSON，保持 CloudKit 兼容的扁平结构。
    var breakdownJSON: String = ""
    var createdAt: Date = Date()

    init(
        day: Date,
        netWorth: Double,
        totalAssets: Double,
        totalLiabilities: Double,
        breakdown: [AssetCategory: Double] = [:],
        createdAt: Date = Date()
    ) {
        self.day = day
        self.netWorth = netWorth
        self.totalAssets = totalAssets
        self.totalLiabilities = totalLiabilities
        self.breakdownJSON = Self.encode(breakdown)
        self.createdAt = createdAt
    }
}

extension DailySnapshot {
    var rawBreakdown: [String: Double] {
        Self.decodeRaw(breakdownJSON)
    }

    static func decodeRaw(_ json: String) -> [String: Double] {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String: Double].self, from: data)
        else { return [:] }
        return raw
    }

    var breakdown: [AssetCategory: Double] {
        var result: [AssetCategory: Double] = [:]
        for (key, value) in rawBreakdown {
            if let category = AssetCategory(rawValue: key) {
                result[category] = value
            }
        }
        return result
    }

    static func encode(_ breakdown: [AssetCategory: Double]) -> String {
        let raw = Dictionary(uniqueKeysWithValues: breakdown.map { ($0.key.rawValue, $0.value) })
        return encodeRaw(raw)
    }

    static func encodeRaw(_ raw: [String: Double]) -> String {
        guard let data = try? JSONEncoder().encode(raw),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }
}
