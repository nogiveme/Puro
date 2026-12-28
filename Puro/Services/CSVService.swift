import Foundation
import SwiftData

/// CSV 的账户数据与 SwiftData 解耦。保留旧文件的列顺序。
struct CSVAccountRow: Equatable, Sendable {
    var name = ""
    var category: AssetCategory = .liquid
    var subType: InvestmentSubType = .other
    var ticker = ""
    var institution = ""
    var balance: Double = 0
    var costBasis: Double = 0
    var shares: Double = 0
    var groupName = ""
    var note = ""
    var investmentAccountName = ""
    var isArchived = false
    var costStatus = ""
    var listedETF = false
    var id: UUID?
    var groupID: UUID?
    var investmentAccountID: UUID?
    var customCategoryID: UUID?
    var customCategoryName = ""
    var symbolName = ""
    var brandHex = ""
    var fixedTypeName: String?
    var fixedPurchasePrice: Double?
    var fixedPurchaseDate: Date?
    var counterparty: String?
    var occurrenceDate: Date?
    var dueDate: Date?
    var dueDayOfMonth: Int?
    var obligationKind: String?
    var disposedAt: Date?
    var artworkID: String?
    var productID: String?
    var cardSource: String?
    var holdingCheckedAt: Date?
}

/// 导入时用于匹配或创建分类、投资账户和分组。
struct CSVDefinition: Equatable, Sendable {
    enum Kind: String, Sendable { case category, broker, group, fixedKind }
    let kind: Kind
    let id: UUID
    let name: String
    var order: Int
    var symbol = ""
    var archived = false
    var scope = ""
    var color = ""
    var legacyGroupID: UUID?
}

enum CSVError: LocalizedError, Equatable {
    case missingHeader
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .missingHeader: "CSV 表头缺少 name 或 balance 列"
        case .invalid(let message): message
        }
    }
}

enum CSVService {
    @MainActor
    static func definitions(in context: ModelContext) throws -> [CSVDefinition] {
        var result: [CSVDefinition] = []
        for category in try context.fetch(FetchDescriptor<CustomAssetCategory>()) {
            result.append(CSVDefinition(kind: .category, id: category.id, name: category.name,
                order: category.sortOrder, symbol: category.symbolName, archived: category.isArchived))
        }
        for broker in try context.fetch(FetchDescriptor<InvestmentAccount>()) {
            result.append(CSVDefinition(kind: .broker, id: broker.id, name: broker.name, order: broker.sortOrder))
        }
        for item in try context.fetch(FetchDescriptor<FixedAssetKind>()) {
            result.append(CSVDefinition(kind: .fixedKind, id: item.id, name: item.name,
                                       order: item.sortOrder, symbol: item.symbolName))
        }
        for group in try context.fetch(FetchDescriptor<AssetGroup>()) {
            result.append(CSVDefinition(kind: .group, id: group.id, name: group.name, order: group.sortOrder,
                                       archived: group.isLegacySource, scope: group.scopeKey,
                                       color: group.colorHex, legacyGroupID: group.legacyGroupID))
        }
        return result
    }

    static func hasValidHeader(_ text: String) -> Bool {
        guard let row = CSVCodec.parse(text: text).first else { return false }
        let keys = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return keys.contains("name") && keys.contains("balance")
    }

    static func parse(text: String) -> [CSVAccountRow] {
        (try? decode(text).accounts) ?? []
    }

    struct Parsed {
        var accounts: [CSVAccountRow] = []
        var definitions: [CSVDefinition] = []
        var issues: [String] = []
    }

    static func decode(_ text: String) throws -> Parsed {
        let rows = CSVCodec.parse(text: text)
        guard let first = rows.first else { throw CSVError.missingHeader }
        var index: [String: Int] = [:]
        for (position, field) in first.enumerated() {
            let key = field.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard index[key] == nil else { throw CSVError.invalid("表头有重名列 \(field)") }
            index[key] = position
        }
        guard index["name"] != nil, index["balance"] != nil else { throw CSVError.missingHeader }
        var result = Parsed()
        for (offset, row) in rows.enumerated().dropFirst() {
            guard row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { continue }
            let cells = Cells(row: row, index: index)
            do {
                try cells.read(into: &result)
            } catch {
                result.issues.append("第 \(offset + 1) 行 · \(error.localizedDescription)")
            }
        }
        return result
    }

    private struct Cells {
        let row: [String]
        let index: [String: Int]

        func raw(_ key: String) -> String {
            guard let offset = index[key.lowercased()], offset < row.count else { return "" }
            return row[offset]
        }

        func get(_ key: String) -> String {
            raw(key).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func optional(_ key: String) -> String? { get(key).isEmpty ? nil : get(key) }

        func uuid(_ key: String) throws -> UUID? {
            guard let text = optional(key) else { return nil }
            guard let value = UUID(uuidString: text) else { throw CSVError.invalid("\(key) 无效") }
            return value
        }

        func number(_ key: String) throws -> Double? {
            guard let text = optional(key) else { return nil }
            guard let value = Double(text), value.isFinite, value >= 0 else {
                throw CSVError.invalid("\(key) 应为非负数")
            }
            return value
        }

        func date(_ key: String) throws -> Date? {
            guard let text = optional(key) else { return nil }
            guard let value = try? Date(text, strategy: .iso8601) else {
                throw CSVError.invalid("\(key) 日期格式不正确")
            }
            return value
        }

        func read(into result: inout Parsed) throws {
            let type = get("type")
            let name = get("name")
            let archived = ["true", "1"].contains(get("archived").lowercased())
            guard !name.isEmpty else { throw CSVError.invalid("缺少名称") }
            if let kind = CSVDefinition.Kind(rawValue: type) {
                guard let id = try uuid("id"), let order = Int(get("sortOrder")), (0...1_000_000).contains(order)
                else { throw CSVError.invalid("\(name) 的标识或顺序无效") }
                result.definitions.append(try CSVDefinition(
                    kind: kind, id: id, name: name, order: order, symbol: get("symbolName"),
                    archived: archived, scope: get("scope"), color: get("brandHex"),
                    legacyGroupID: uuid("legacyGroupID")
                ))
                return
            }
            guard type.isEmpty || type.lowercased() == "account" else {
                throw CSVError.invalid("未知记录类型 \(type)")
            }
            let categoryName = optional("category") ?? AssetCategory.liquid.rawValue
            guard let category = AssetCategory(rawValue: categoryName) else {
                throw CSVError.invalid("未识别的分类 \(categoryName)，请核对并修正 category")
            }
            guard let amount = try number("balance") else { throw CSVError.invalid("缺少余额或估值") }
            var item = CSVAccountRow(name: name, category: category,
                subType: InvestmentSubType(rawValue: get("subType")) ?? .other, ticker: get("ticker"),
                institution: get("institution"), balance: amount, costBasis: try number("costBasis") ?? 0,
                shares: try number("shares") ?? 0, groupName: get("group"), note: raw("note"),
                investmentAccountName: get("investmentAccount"), isArchived: archived,
                costStatus: get("costStatus"), listedETF: get("listedETF") == "1")
            item.id = try uuid("id")
            item.groupID = try uuid("groupID")
            item.investmentAccountID = try uuid("investmentAccountID")
            item.customCategoryID = try uuid("customCategoryID")
            item.customCategoryName = get("customCategoryName")
            item.symbolName = get("symbolName")
            item.brandHex = get("brandHex")
            item.fixedTypeName = optional("fixedTypeName")
            item.fixedPurchasePrice = try number("fixedPurchasePrice")
            item.fixedPurchaseDate = try date("fixedPurchaseDate")
            item.counterparty = optional("counterparty")
            item.occurrenceDate = try date("occurrenceDate")
            item.dueDate = try date("dueDate")
            if let day = optional("dueDayOfMonth") {
                guard let value = Int(day), (1...31).contains(value) else {
                    throw CSVError.invalid("还款日无效")
                }
                item.dueDayOfMonth = value
            }
            item.obligationKind = optional("obligationKind")
            item.disposedAt = try date("disposedAt")
            item.artworkID = optional("artworkID")
            item.productID = optional("productID")
            item.cardSource = optional("cardSource")
            item.holdingCheckedAt = try date("holdingCheckedAt")
            result.accounts.append(item)
        }
    }

    static func makeAccounts(from rows: [CSVAccountRow], startingOrder: Int) -> [AssetAccount] {
        rows.enumerated().map { offset, row in
            let account = AssetAccount(
                name: row.name, category: row.category, subType: row.category == .investment ? row.subType : .other,
                ticker: row.ticker, institution: row.institution,
                symbolName: row.symbolName.isEmpty ? symbolName(for: row) : row.symbolName,
                brandHex: row.brandHex.isEmpty ? row.category.defaultBrandHex : row.brandHex,
                balance: row.balance, costBasis: row.costBasis, shares: row.shares, sortOrder: startingOrder + offset,
                note: row.note, groupName: row.groupName, investmentAccountName: row.investmentAccountName,
                isArchived: row.isArchived
            )
            if let id = row.id { account.id = id }
            account.costStatusRaw = row.costStatus
            account.isExchangeTradedFund = row.listedETF && HoldingsMarket.isETF(row.ticker)
            account.groupID = row.groupID
            account.customCategoryID = row.customCategoryID
            account.investmentAccountID = row.investmentAccountID
            account.fixedTypeName = row.fixedTypeName
            account.fixedPurchasePrice = row.fixedPurchasePrice
            account.fixedPurchaseDate = row.fixedPurchaseDate
            account.counterparty = row.counterparty
            account.occurrenceDate = row.occurrenceDate
            account.dueDate = row.dueDate
            account.dueDayOfMonth = row.dueDayOfMonth
            account.obligationKind = row.obligationKind
            account.disposedAt = row.disposedAt
            account.artworkID = row.artworkID
            account.productID = row.productID
            account.cardSource = row.cardSource
            account.holdingCheckedAt = row.holdingCheckedAt
            return account
        }
    }

    private static func symbolName(for row: CSVAccountRow) -> String {
        if row.category == .investment {
            return row.subType == .fund ? "chart.pie.fill" : "chart.line.uptrend.xyaxis"
        }
        return row.category.symbolName
    }
}
