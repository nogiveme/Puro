import Foundation
import SwiftData

/// App Group 与 CloudKit 标识；需要在 Apple Developer / Xcode 中一次性配置。
enum AppGroup {
    static let identifier = "group.com.hanwei.puro"
    static let cloudKitContainer = "iCloud.com.hanwei.puro"
}

/// SwiftData 容器工厂：配置了 App Group + iCloud 时用共享/云容器，否则安全回退本地。
enum ModelContainerFactory {

    static func schema() -> Schema {
        Schema([
            AssetAccount.self,
            BalanceRecord.self,
            DailySnapshot.self,
            AssetGroup.self,
            CustomAssetCategory.self,
            FixedAssetKind.self,
            BusinessEvent.self,
            RecurringRule.self,
            InvestmentAccount.self,
            CaptureEntry.self,
            CaptureBinding.self,
            CapturePosting.self,
            CaptureSubmission.self,
            HoldingsBatch.self,
        ])
    }

    /// 共享库暂不可用时，避免把同一批凭证导入回退库。
    @MainActor private(set) static var sharedStoreUnavailable = false

    @MainActor static func makeShared() throws -> ModelContainer {
        let schema = schema()

        // 只有 entitlement 真正可用时才尝试共享容器；否则静默回退，避免 TestFlight 启动崩溃。
        if FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppGroup.identifier
        ) != nil {
            let sharedConfiguration = ModelConfiguration(
                schema: schema,
                groupContainer: .identifier(AppGroup.identifier),
                cloudKitDatabase: .automatic
            )
            if let shared = try? ModelContainer(
                for: schema,
                configurations: [sharedConfiguration]
            ) {
                return shared
            }
            sharedStoreUnavailable = true
        }

        let localConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        return try ModelContainer(for: schema, configurations: [localConfiguration])
    }

    static func makeInMemory() throws -> ModelContainer {
        let schema = schema()
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

/// App 级单例。新账本保持为空。
@MainActor
enum AppEnvironment {
    static let container: ModelContainer = {
        do {
            return try ModelContainerFactory.makeShared()
        } catch {
            fatalError("无法初始化 SwiftData 容器：\(error)")
        }
    }()

    // 后台快捷指令只保存图片识别结果。正式账本维护由首个前台窗口触发。
    private static var didStart = false

    static func refreshLedgerDay() {
        guard didStart, !ModelContainerFactory.sharedStoreUnavailable else { return }
        do {
            // 不提交或回滚主上下文中尚未确认的编辑。
            try SnapshotService.refreshDay(context: ModelContext(container))
        } catch {
            NSLog("每日快照更新失败，将在下次进入前台时重试")
        }
    }

    static func startForegroundLedger() {
        guard !didStart, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        didStart = true
        let context = container.mainContext
        guard !ModelContainerFactory.sharedStoreUnavailable else { return }
        do {
            try LegacyDemoCleanup.run(in: context)
            try AssetOrganization.migrate(in: context)
            try SnapshotService.backfill(context: context)
            _ = try RecurringEngine.applyDueRules(context: context)
            try SnapshotService.captureToday(context: context)
        } catch {
            context.rollback()
            NSLog("账本维护未完成，将在下次启动重试")
        }
    }
}
