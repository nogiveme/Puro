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
            RecurringRule.self,
            InvestmentAccount.self,
        ])
    }

    static func makeShared() throws -> ModelContainer {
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
            let container = try ModelContainerFactory.makeShared()
            // 测试使用独立的内存容器。
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                let context = container.mainContext
                do {
                    try LegacyDemoCleanup.run(in: context)
                } catch {
                    context.rollback()
                    NSLog("旧版演示数据清理失败，将在下次启动重试：%@", error.localizedDescription)
                    return container
                }
                try? SnapshotService.backfill(context: context)
                _ = try? RecurringEngine.applyDueRules(context: context)
                try? SnapshotService.captureToday(context: context)
            }
            return container
        } catch {
            fatalError("无法初始化 SwiftData 容器：\(error)")
        }
    }()
}
