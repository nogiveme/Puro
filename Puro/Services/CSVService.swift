import Foundation
import SwiftData

/// CSV 里的一行账户（与 `@Model` 解耦，便于解析测试）。
struct CSVAccountRow: Equatable, Sendable {
    var name: String = ""
    var category: AssetCategory = .liquid
    var subType: InvestmentSubType = .other
    var ticker: String = ""
    var institution: String = ""
    var balance: Double = 0
    var costBasis: Double = 0
    var shares: Double = 0
    var groupName: String = ""
    var note: String = ""
    var investmentAccountName: String = ""
    var isArchived: Bool = false
}

enum CSVError: LocalizedError, Equatable {
    case missingHeader

    var errorDescription: String? {
        switch self {
        case .missingHeader: "CSV 表头缺少 name 或 balance 列"
        }
    }
}

/// 账户 CSV 导出 / 解析 / 导入。文件固定为 UTF-8 带 BOM，方便 Excel 直接打开。
enum CSVService {

    static let header = [
        "type", "name", "category", "subType", "ticker", "institution",
        "balance", "costBasis", "shares", "group", "investmentAccount", "note", "archived",
    ]

    // MARK: Export

    @MainActor
    static func export(accounts: [AssetAccount]) -> String {
        let rows = accounts
            .sorted { $0.sortOrder < $1.sortOrder }
            .map { account in
                CSVAccountRow(
                    name: account.name,
                    category: account.category,
                    subType: account.subType,
                    ticker: account.ticker,
                    institution: account.institution,
                    balance: account.balance,
                    costBasis: account.costBasis,
                    shares: account.shares,
                    groupName: account.groupName,
                    note: account.note,
                    investmentAccountName: account.investmentAccountName,
                    isArchived: account.isArchived
                )
            }
        return exportRows(rows)
    }

    static func exportRows(_ rows: [CSVAccountRow]) -> String {
        var lines: [[String]] = [header]
        for row in rows {
            lines.append([
                "account",
                row.name,
                row.category.rawValue,
                row.subType.rawValue,
                row.ticker,
                row.institution,
                number(row.balance),
                number(row.costBasis),
                number(row.shares),
                row.groupName,
                row.investmentAccountName,
                row.note,
                row.isArchived ? "1" : "0",
            ])
        }
        let body = lines
            .map { $0.map(CSVCodec.escape).joined(separator: ",") }
            .joined(separator: "\r\n")
        return "\u{FEFF}" + body + "\r\n"
    }

    // MARK: Parse

    static func hasValidHeader(_ text: String) -> Bool {
        let rows = CSVCodec.parse(text: text)
        guard let headerRow = rows.first else { return false }
        let keys = headerRow.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return keys.contains("name") && keys.contains("balance")
    }

    static func parse(text: String) -> [CSVAccountRow] {
        let rows = CSVCodec.parse(text: text)
        guard let headerRow = rows.first else { return [] }

        var index: [String: Int] = [:]
        for (offset, key) in headerRow.enumerated() {
            index[key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = offset
        }
        guard index["name"] != nil, index["balance"] != nil else { return [] }

        func value(_ row: [String], _ key: String) -> String {
            guard let offset = index[key], offset < row.count else { return "" }
            return row[offset].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var result: [CSVAccountRow] = []
        for row in rows.dropFirst() {
            guard !row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
                continue
            }
            let name = value(row, "name")
            guard !name.isEmpty,
                  let balance = Double(value(row, "balance")),
                  balance >= 0
            else { continue }

            let type = value(row, "type").lowercased()
            guard type.isEmpty || type == "account" else { continue }

            result.append(
                CSVAccountRow(
                    name: name,
                    category: AssetCategory(rawValue: value(row, "category")) ?? .liquid,
                    subType: InvestmentSubType(rawValue: value(row, "subtype")) ?? .other,
                    ticker: value(row, "ticker"),
                    institution: value(row, "institution"),
                    balance: balance,
                    costBasis: Double(value(row, "costbasis")) ?? 0,
                    shares: Double(value(row, "shares")) ?? 0,
                    groupName: value(row, "group"),
                    investmentAccountName: value(row, "investmentaccount"),
                    note: value(row, "note"),
                    isArchived: value(row, "archived") == "1"
                        || value(row, "archived").lowercased() == "true"
                )
            )
        }
        return result
    }

    // MARK: Import

    @MainActor
    static func importAccounts(from text: String, context: ModelContext) throws -> Int {
        guard hasValidHeader(text) else { throw CSVError.missingHeader }
        let rows = parse(text: text)
        guard !rows.isEmpty else { return 0 }

        let existing = try context.fetch(FetchDescriptor<AssetAccount>())
        let nextOrder = (existing.map(\.sortOrder).max() ?? 0) + 1
        let accounts = makeAccounts(from: rows, startingOrder: nextOrder)
        try LedgerEngine.createAccounts(accounts, context: context)
        return accounts.count
    }

    static func makeAccounts(from rows: [CSVAccountRow], startingOrder: Int) -> [AssetAccount] {
        rows.enumerated().map { offset, row in
            AssetAccount(
                name: row.name,
                category: row.category,
                subType: row.category == .investment ? row.subType : .other,
                ticker: row.ticker,
                institution: row.institution,
                symbolName: symbolName(for: row),
                brandHex: brandHex(for: row.category),
                balance: row.balance,
                costBasis: row.costBasis,
                shares: row.shares,
                sortOrder: startingOrder + offset,
                note: row.note,
                groupName: row.groupName,
                investmentAccountName: row.investmentAccountName,
                isArchived: row.isArchived
            )
        }
    }

    // MARK: Helpers

    private static func number(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.0001 {
            return String(Int64(value.rounded()))
        }
        return String(format: "%.2f", value)
    }

    private static func symbolName(for row: CSVAccountRow) -> String {
        if row.category == .investment {
            return row.subType == .fund ? "chart.pie.fill" : "chart.line.uptrend.xyaxis"
        }
        return row.category.symbolName
    }

    private static func brandHex(for category: AssetCategory) -> String {
        switch category {
        case .investment: "#6C5CE7"
        case .liquid: "#0A84FF"
        case .fixed: "#10B981"
        case .receivable: "#F59E0B"
        case .liability: "#EF4444"
        }
    }
}
