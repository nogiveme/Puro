import XCTest
import SwiftData
@testable import Puro

@MainActor
final class AssetOrganizationTests: XCTestCase {
    private var containers: [ModelContainer] = []

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.makeInMemory()
        containers.append(container)
        return container.mainContext
    }

    func testMigrationSplitsAcrossAccountsAndCategoriesOnceIncludingArchives() throws {
        let context = try makeContext()
        let broker = InvestmentAccount(name: "证券")
        let legacy = AssetGroup(name: "长期", colorHex: "#778899", sortOrder: 8)
        let unused = AssetGroup(name: "空组")
        context.insert(broker)
        context.insert(legacy)
        context.insert(unused)
        let first = AssetAccount(name: "基金", category: .investment, balance: 10, groupName: legacy.name,
                                 investmentAccountName: broker.name)
        let second = AssetAccount(name: "基金", category: .investment, balance: 20, groupName: legacy.name)
        let third = AssetAccount(name: "储蓄", category: .liquid, balance: 30, groupName: legacy.name)
        let archived = AssetAccount(name: "车", category: .fixed, institution: "汽车", balance: 40,
                                    groupName: legacy.name, isArchived: true)
        let debt = AssetAccount(name: "旧借款", category: .liability, institution: "旧名称", balance: 4)
        let items = [first, second, third, archived, debt]
        for item in items { context.insert(item) }
        try context.save()
        let original = LedgerEngine.summary(accounts: items, snapshots: [])
        try AssetOrganization.migrate(in: context)
        let groupIDs = items.compactMap(\.groupID)
        XCTAssertEqual(Set(groupIDs).count, 4)
        XCTAssertEqual(first.investmentAccountID, broker.id)
        XCTAssertNil(second.investmentAccountID)
        XCTAssertEqual(archived.fixedTypeName, "汽车")
        XCTAssertNil(debt.counterparty)
        XCTAssertEqual(debt.institution, "旧名称")
        XCTAssertTrue(legacy.isLegacySource)
        XCTAssertFalse(unused.isLegacySource)
        let migrated = try context.fetch(FetchDescriptor<AssetGroup>()).filter { $0.legacyGroupID == legacy.id }
        XCTAssertEqual(migrated.count, 4)
        XCTAssertTrue(migrated.allSatisfy { $0.colorHex == legacy.colorHex && $0.sortOrder == legacy.sortOrder })
        for item in [first, second, third, archived] {
            XCTAssertEqual(migrated.first(where: { $0.id == item.groupID })?.scopeKey, item.groupScope?.key)
        }
        // 模拟另一个设备独立迁移后返回的一份重复定义。
        let copy = try XCTUnwrap(migrated.first)
        let duplicate = AssetGroup(name: copy.name, colorHex: copy.colorHex,
                                   sortOrder: copy.sortOrder, scopeKey: copy.scopeKey)
        duplicate.id = copy.id
        duplicate.legacyGroupID = copy.legacyGroupID
        context.insert(duplicate)
        try context.save()
        try AssetOrganization.migrate(in: context)
        try AssetOrganization.migrate(in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssetGroup>()), 6)
        XCTAssertEqual(items.compactMap(\.groupID), groupIDs)
        let after = LedgerEngine.summary(accounts: items, snapshots: [])
        XCTAssertEqual(after.totalAssets, original.totalAssets)
        XCTAssertEqual(after.totalLiabilities, original.totalLiabilities)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BalanceRecord>()), 0)
    }

    func testAmbiguousNamesRemainForReview() throws {
        let context = try makeContext()
        for _ in 0..<2 {
            context.insert(AssetGroup(name: "旧组"))
            context.insert(InvestmentAccount(name: "券商"))
        }
        let stock = AssetAccount(name: "股票", category: .investment, groupName: "旧组", investmentAccountName: "券商")
        let cash = AssetAccount(name: "现金", category: .liquid, groupName: "旧组")
        context.insert(stock)
        context.insert(cash)
        try AssetOrganization.migrate(in: context)
        XCTAssertNil(stock.investmentAccountID)
        XCTAssertNil(stock.groupScope)
        XCTAssertNil(stock.groupID)
        XCTAssertNil(cash.groupID)
        XCTAssertEqual(cash.groupName, "旧组")
    }

    func testEditingGroupsDoesNotLeakAcrossScopes() throws {
        let context = try makeContext()
        let liquid = GroupScope(category: .liquid)
        let fixed = GroupScope(category: .fixed)
        let a = try AssetOrganization.editGroup(nil, name: "  家庭 ", scope: liquid, in: context)
        let b = try AssetOrganization.editGroup(nil, name: "家庭", scope: fixed, in: context)
        XCTAssertThrowsError(try AssetOrganization.editGroup(nil, name: "家庭", scope: liquid, in: context))
        let cash = AssetAccount(name: "现金", category: .liquid, isArchived: true)
        let home = AssetAccount(name: "住宅", category: .fixed)
        context.insert(cash)
        context.insert(home)
        try AssetOrganization.assignGroup(a.id, to: cash, in: context)
        try AssetOrganization.assignGroup(b.id, to: home, in: context)
        XCTAssertThrowsError(try AssetOrganization.assignGroup(b.id, to: cash, in: context))
        try AssetOrganization.editGroup(a, name: "储蓄", scope: liquid, in: context)
        XCTAssertEqual(cash.groupName, "储蓄")
        XCTAssertEqual(home.groupName, "家庭")
        XCTAssertThrowsError(try AssetOrganization.deleteGroup(a, scope: fixed, in: context))
        try AssetOrganization.deleteGroup(a, scope: liquid, in: context)
        try context.save()
        XCTAssertNil(cash.groupID)
        XCTAssertEqual(cash.groupName, "")
        XCTAssertEqual(home.groupID, b.id)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssetAccount>()), 2)
    }

    func testMoveKeepsStableIdentityAndHistoryAndPausesOldRules() throws {
        let context = try makeContext()
        let item = AssetAccount(name: "手表", category: .fixed, balance: 800)
        let id = item.id
        context.insert(item)
        let rule = RecurringRule(title: "估值", amount: 1, category: .fixed, accountID: id)
        context.insert(rule)
        let original = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: Date()))
        try SnapshotService.capture(day: original, context: context)
        let category = try AssetOrganization.editCategory(nil, name: "收藏品", symbol: "watch", in: context)
        XCTAssertThrowsError(try AssetOrganization.editCategory(nil, name: "投资", symbol: "chart", in: context))
        let key = GroupScope.customKey(category.id)
        let scope = GroupScope(category: .fixed, customCategoryID: category.id)
        let group = try AssetOrganization.editGroup(nil, name: "腕表", scope: scope, in: context)
        try AssetOrganization.move(item, to: category.id, groupID: group.id, in: context)
        try SnapshotService.captureToday(context: context)
        XCTAssertEqual(item.id, id)
        XCTAssertEqual(item.groupID, group.id)
        XCTAssertFalse(rule.isEnabled)
        XCTAssertTrue(rule.needsAccountSelection)
        XCTAssertNil(RecurringEngine.targetAccount(for: rule, in: [item]))
        XCTAssertThrowsError(try AssetOrganization.archiveCategory(category, in: context))
        try AssetOrganization.editCategory(category, name: "藏品", symbol: "watch", in: context)
        let summary = LedgerEngine.summary(accounts: [item], snapshots: [], customCategories: [category])
        XCTAssertEqual(summary.netWorth, 800)
        XCTAssertEqual(summary.total(for: .fixed), 0)
        XCTAssertEqual(summary.shares.first { $0.id == key }?.title, "藏品")
        XCTAssertEqual(summary.shares.first { $0.id == key }?.share, 1)
        let history = try context.fetch(FetchDescriptor<DailySnapshot>(sortBy: [SortDescriptor(\.day)]))
        XCTAssertEqual(history.first?.breakdown[.fixed], 800)
        XCTAssertEqual(history.last?.rawBreakdown[key], 800)
        XCTAssertEqual(history.last?.breakdown[.fixed], 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BalanceRecord>()), 0)
        try AssetOrganization.move(item, to: nil, in: context)
        XCTAssertNil(item.groupID)
        XCTAssertEqual(item.fixedTypeName, "其他")
        try AssetOrganization.archiveCategory(category, in: context)
        XCTAssertThrowsError(try AssetOrganization.move(item, to: category.id, in: context))
    }

    func testBackfillCopiesUnknownKeysWithoutReinterpretingThem() throws {
        let context = try makeContext()
        let today = Calendar.current.startOfDay(for: Date())
        let day = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -3, to: today))
        let sample = DailySnapshot(day: day, netWorth: 500, totalAssets: 500, totalLiabilities: 0)
        sample.breakdownJSON = DailySnapshot.encodeRaw([GroupScope.customKey(UUID()): 400, "future": 100])
        context.insert(sample)
        try context.save()
        try SnapshotService.backfill(context: context)
        let history = try context.fetch(FetchDescriptor<DailySnapshot>())
        XCTAssertEqual(history.count, 3)
        XCTAssertTrue(history.allSatisfy { $0.breakdownJSON == sample.breakdownJSON })
    }

    func testCSVRestoresDefinitionsGroupsAndFinancialFieldsAndSkipsRepeatedImports() throws {
        let source = try makeContext()
        let target = try makeContext()
        let stamp = Date(timeIntervalSince1970: 1_750_000_000)
        let category = try AssetOrganization.editCategory(nil, name: "收藏品", symbol: "watch", in: source)
        let scope = GroupScope(category: .fixed, customCategoryID: category.id)
        let group = try AssetOrganization.editGroup(nil, name: "个人", scope: scope, in: source)
        let empty = try AssetOrganization.editGroup(nil, name: "空组", scope: scope, in: source)
        let broker = InvestmentAccount(name: "证券")
        source.insert(broker)
        let kind = FixedAssetKind(name: "首饰", symbolName: "diamond")
        source.insert(kind)
        let cash = AssetAccount(name: "借记卡", category: .liquid, balance: 25.25)
        cash.artworkID = "art-id"
        cash.productID = "prod-id"
        cash.cardSource = "library"
        let item = AssetAccount(name: "吊坠", category: .fixed, balance: 800, note: "第一行\n第二行")
        item.customCategoryID = category.id
        item.fixedTypeName = kind.name
        item.fixedPurchaseDate = stamp
        item.fixedPurchasePrice = 750.5
        try AssetOrganization.assignGroup(group.id, to: item, in: source)
        let debt = AssetAccount(name: "购车", category: .liability, balance: 300)
        debt.counterparty = "甲"
        debt.occurrenceDate = stamp
        debt.dueDate = stamp.addingTimeInterval(86_400)
        debt.dueDayOfMonth = 12
        debt.obligationKind = "autoLoan"
        let stock = AssetAccount(name: "ETF", category: .investment, subType: .fund, ticker: "510300",
                                 balance: 200, shares: 100, investmentAccountName: broker.name)
        stock.investmentAccountID = broker.id
        stock.holdingCheckedAt = stamp
        stock.costStatusRaw = "unknown"
        stock.isExchangeTradedFund = true
        let archived = AssetAccount(name: "已出售", category: .fixed, balance: 75, isArchived: true)
        archived.disposedAt = stamp
        for account in [cash, item, debt, stock, archived] { source.insert(account) }
        try source.save()
        let csv = try CSVService.export(context: source)
        let plan = try CSVService.preview(text: csv, context: target)
        XCTAssertTrue(plan.canSave, plan.issues.joined(separator: " "))
        XCTAssertEqual(plan.additions.count, 5)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<AssetAccount>()), 0)
        XCTAssertEqual(try CSVService.importAccounts(from: csv, context: target, expected: plan), 5)
        let check = ModelContext(target.container)
        let items = try check.fetch(FetchDescriptor<AssetAccount>())
        func row(_ id: UUID) throws -> AssetAccount { try XCTUnwrap(items.first { $0.id == id }) }
        XCTAssertEqual(try row(cash.id).artworkID, cash.artworkID)
        XCTAssertEqual(try row(cash.id).productID, cash.productID)
        XCTAssertEqual(try row(cash.id).cardSource, cash.cardSource)
        XCTAssertEqual(try row(item.id).customCategoryID, category.id)
        XCTAssertEqual(try row(item.id).groupID, group.id)
        XCTAssertEqual(try row(item.id).note, item.note)
        XCTAssertEqual(try row(item.id).fixedTypeName, kind.name)
        XCTAssertEqual(try row(item.id).fixedPurchaseDate, stamp)
        XCTAssertEqual(try row(item.id).fixedPurchasePrice, 750.5)
        XCTAssertEqual(try row(debt.id).counterparty, "甲")
        XCTAssertEqual(try row(debt.id).dueDayOfMonth, 12)
        XCTAssertEqual(try row(debt.id).obligationKind, "autoLoan")
        XCTAssertEqual(try row(debt.id).occurrenceDate, stamp)
        XCTAssertEqual(try row(debt.id).dueDate, debt.dueDate)
        XCTAssertEqual(try row(stock.id).investmentAccountID, broker.id)
        XCTAssertEqual(try row(stock.id).holdingCheckedAt, stamp)
        XCTAssertTrue(try row(stock.id).isExchangeTradedFund)
        XCTAssertFalse(try row(stock.id).hasKnownCost)
        XCTAssertTrue(try row(archived.id).isArchived)
        XCTAssertEqual(try row(archived.id).disposedAt, stamp)
        XCTAssertEqual(try check.fetch(FetchDescriptor<AssetGroup>()).first { $0.id == empty.id }?.scopeKey, scope.key)
        XCTAssertEqual(try check.fetch(FetchDescriptor<DailySnapshot>()).first?.netWorth, 725.25)
        let repeated = try CSVService.preview(text: csv, context: check)
        XCTAssertEqual(repeated.skipped.count, 5)
        XCTAssertFalse(repeated.canSave)
        XCTAssertEqual(try CSVService.importAccounts(from: csv, context: check), 0)
    }

    func testCSVLegacyScopeResolutionAndStalePreview() throws {
        let context = try makeContext()
        let csv = "name,category,balance,group,investmentAccount\n持仓,investment,100,长期,证券\n现金,liquid,33,长期,"
        let preview = try CSVService.preview(text: csv, context: context)
        XCTAssertEqual(preview.additions.count, 3)
        XCTAssertEqual(Set(preview.accounts.compactMap(\.groupID)).count, 2)
        XCTAssertEqual(try CSVService.importAccounts(from: csv, context: context, expected: preview), 2)
        XCTAssertThrowsError(try CSVService.importAccounts(from: csv, context: context, expected: preview))
        XCTAssertEqual(try CSVService.importAccounts(from: csv, context: context), 0)
    }

    func testCSVUnknownCategoryAndConflictingGroupBlockEntireImport() throws {
        let context = try makeContext()
        let csv = "name,category,balance\n现金,liquid,300\n未知,future,10"
        let preview = try CSVService.preview(text: csv, context: context)
        XCTAssertFalse(preview.canSave)
        XCTAssertEqual(preview.issues.count, 1)
        XCTAssertThrowsError(try CSVService.importAccounts(from: csv, context: context))
        let group = try AssetOrganization.editGroup(nil, name: "个人", scope: GroupScope(category: .liquid), in: context)
        try context.save()
        let invalid = CSVService.exportRows([CSVAccountRow(name: "相机", category: .fixed, balance: 80,
                                                          groupID: group.id)])
        XCTAssertFalse(try CSVService.preview(text: invalid, context: context).canSave)
        XCTAssertThrowsError(try CSVService.importAccounts(from: invalid, context: context))
        let check = ModelContext(context.container)
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<AssetAccount>()), 0)
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<DailySnapshot>()), 0)
    }

    func testCSVRejectsDuplicateIDWithTwoBalancesAndKeepsUnresolvedLegacyNames() throws {
        let context = try makeContext()
        let holding = CSVAccountRow(name: "待核对持仓", category: .investment, balance: 10,
                                    groupName: "旧组", investmentAccountName: "旧券商", id: UUID())
        var conflict = holding
        conflict.balance = 20
        let duplicate = CSVService.exportRows([holding, conflict])
        XCTAssertFalse(try CSVService.preview(text: duplicate, context: context).canSave)
        XCTAssertThrowsError(try CSVService.importAccounts(from: duplicate, context: context))
        let groups = (0..<2).map { CSVDefinition(kind: .group, id: UUID(), name: "旧组", order: $0) }
        let csv = CSVService.exportRows([holding], definitions: groups)
        let plan = try CSVService.preview(text: csv, context: context)
        XCTAssertTrue(plan.canSave, plan.issues.joined(separator: " "))
        XCTAssertEqual(plan.additions, groups)
        XCTAssertEqual(try CSVService.importAccounts(from: csv, context: context, expected: plan), 1)
        let check = ModelContext(context.container)
        try AssetOrganization.migrate(in: check)
        let restored = try XCTUnwrap(try check.fetch(FetchDescriptor<AssetAccount>()).first)
        XCTAssertNil(restored.investmentAccountID)
        XCTAssertNil(restored.groupID)
        XCTAssertEqual(restored.investmentAccountName, "旧券商")
        XCTAssertEqual(restored.groupName, "旧组")
    }

    func testCurrencyLabelsRetainCodeAndSymbol() {
        XCTAssertEqual(AppCurrency.cny.settingsLabel, "CNY ¥")
        XCTAssertEqual(AppCurrency.usd.settingsLabel, "USD $")
        XCTAssertEqual(AppCurrency.hkd.settingsLabel, "HKD HK$")
        XCTAssertEqual(AppCurrency.chf.settingsLabel, "CHF")
    }
}
