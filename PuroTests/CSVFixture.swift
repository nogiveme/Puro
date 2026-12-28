import Foundation
import SwiftData
@testable import Puro

/// 仅供导入测试构造旧版 CSV 文件。
enum CSVFixture {
    private static let header = [
        "type", "name", "category", "subType", "ticker", "institution",
        "balance", "costBasis", "shares", "group", "investmentAccount", "note", "archived",
        "costStatus", "listedETF", "id", "groupID", "investmentAccountID", "customCategoryID",
        "customCategoryName", "symbolName", "brandHex", "scope", "sortOrder", "legacyGroupID",
        "fixedTypeName", "fixedPurchasePrice", "fixedPurchaseDate", "counterparty", "occurrenceDate",
        "dueDate", "dueDayOfMonth", "obligationKind", "disposedAt", "artworkID", "productID",
        "cardSource", "holdingCheckedAt"
    ]

    @MainActor
    static func make(context: ModelContext) throws -> String {
        let accounts = try context.fetch(FetchDescriptor<AssetAccount>())
        return try make(accounts: accounts, definitions: CSVService.definitions(in: context))
    }

    @MainActor
    static func make(accounts: [AssetAccount], definitions: [CSVDefinition] = []) -> String {
        let rows = accounts.sorted { $0.sortOrder < $1.sortOrder }.map { account in
            var row = CSVAccountRow(name: account.name, category: account.category, subType: account.subType,
                ticker: account.ticker, institution: account.institution, balance: account.balance,
                costBasis: account.costBasis, shares: account.shares, groupName: account.groupName, note: account.note,
                investmentAccountName: account.investmentAccountName, isArchived: account.isArchived,
                costStatus: account.category == .investment && !account.hasKnownCost ? "unknown" : account.costStatusRaw,
                listedETF: account.isExchangeTradedFund, id: account.id, groupID: account.groupID,
                investmentAccountID: account.investmentAccountID, customCategoryID: account.customCategoryID)
            row.customCategoryName = definitions.first { $0.id == account.customCategoryID && $0.kind == .category }?.name ?? ""
            row.symbolName = account.symbolName
            row.brandHex = account.brandHex
            row.fixedTypeName = account.fixedTypeName
            row.fixedPurchasePrice = account.fixedPurchasePrice
            row.fixedPurchaseDate = account.fixedPurchaseDate
            row.counterparty = account.counterparty
            row.occurrenceDate = account.occurrenceDate
            row.dueDate = account.dueDate
            row.dueDayOfMonth = account.dueDayOfMonth
            row.obligationKind = account.obligationKind
            row.disposedAt = account.disposedAt
            row.artworkID = account.artworkID
            row.productID = account.productID
            row.cardSource = account.cardSource
            row.holdingCheckedAt = account.holdingCheckedAt
            return row
        }
        return make(rows, definitions: definitions)
    }

    static func make(_ rows: [CSVAccountRow], definitions: [CSVDefinition] = []) -> String {
        var lines = [header]
        for definition in definitions {
            let values = [
                "type": definition.kind.rawValue, "name": definition.name, "id": definition.id.uuidString,
                "scope": definition.scope, "sortOrder": String(definition.order),
                "symbolName": definition.symbol, "brandHex": definition.color,
                "archived": definition.archived ? "1" : "0",
                "legacyGroupID": definition.legacyGroupID?.uuidString ?? ""
            ]
            lines.append(header.map { values[$0] ?? "" })
        }
        for row in rows {
            var columns = [
                "account", row.name, row.category.rawValue, row.subType.rawValue, row.ticker, row.institution,
                number(row.balance), row.costStatus == "unknown" ? "" : number(row.costBasis), number(row.shares),
                row.groupName, row.investmentAccountName, row.note, row.isArchived ? "1" : "0",
                row.costStatus, row.listedETF ? "1" : "0"
            ]
            columns += [row.id?.uuidString ?? "", row.groupID?.uuidString ?? "",
                        row.investmentAccountID?.uuidString ?? "", row.customCategoryID?.uuidString ?? "",
                        row.customCategoryName, row.symbolName, row.brandHex, "", "", ""]
            columns += [row.fixedTypeName ?? "", row.fixedPurchasePrice.map(number) ?? "",
                        dateText(row.fixedPurchaseDate), row.counterparty ?? "", dateText(row.occurrenceDate),
                        dateText(row.dueDate), row.dueDayOfMonth.map { String($0) } ?? ""]
            columns += [row.obligationKind ?? "", dateText(row.disposedAt), row.artworkID ?? "",
                        row.productID ?? "", row.cardSource ?? "", dateText(row.holdingCheckedAt)]
            lines.append(columns)
        }
        let body = lines.map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n")
        return "\u{FEFF}" + body + "\r\n"
    }

    private static func dateText(_ date: Date?) -> String { date?.ISO8601Format() ?? "" }

    private static func number(_ value: Double) -> String {
        if let whole = Int64(exactly: value) { return String(whole) }
        return String(value)
    }

    private static func escape(_ field: String) -> String {
        let needsQuoting = field.contains(",")
            || field.contains("\"")
            || field.contains("\n")
            || field.contains("\r")
        guard needsQuoting else { return field }
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
