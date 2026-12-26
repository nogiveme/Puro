import Foundation
import SwiftData

/// 自定义分组（Phase 4 起支持增删改）。
@Model
final class AssetGroup {
    var id: UUID = UUID()
    var name: String = ""
    var colorHex: String = "#556DEA"
    var sortOrder: Int = 0
    /// 空值仅用于升级前未明确归属的分组。
    var scopeKey: String = ""
    var legacyGroupID: UUID?
    /// 保留已拆分的旧组供延迟同步的明细使用，删除最后一个新组后也不再显示为待认领。
    var isLegacySource: Bool = false
    var createdAt: Date = Date()

    init(name: String, colorHex: String = "#556DEA", sortOrder: Int = 0, scopeKey: String = "") {
        self.id = UUID()
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.scopeKey = scopeKey
        self.createdAt = Date()
    }
}
