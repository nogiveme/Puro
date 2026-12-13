import Foundation
import SwiftData

/// SwiftData 容器工厂：Phase 1～4 使用纯本地容器，Phase 5 再切换到 App Group + CloudKit。
enum ModelContainerFactory {

    static func schema() -> Schema {
        Schema([
            AssetAccount.self,
            BalanceRecord.self,
            DailySnapshot.self,
            AssetGroup.self,
            RecurringRule.self,
        ])
    }

    static func makeShared() throws -> ModelContainer {
        let schema = schema()
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    static func makeInMemory() throws -> ModelContainer {
        let schema = schema()
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

/// App 级单例。首次启动注入演示数据，保证 TestFlight 打开即见设计稿界面。
@MainActor
enum AppEnvironment {
    static let container: ModelContainer = {
        do {
            let container = try ModelContainerFactory.makeShared()
            // 单元测试宿主 App 不需要演示数据，避免拖慢 CI。
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                try PreviewSeeder.seedIfNeeded(in: container)
                let context = container.mainContext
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
