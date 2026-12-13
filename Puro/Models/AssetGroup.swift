import Foundation
import SwiftData

/// 自定义分组（Phase 4 起支持增删改）。
@Model
final class AssetGroup {
    var id: UUID = UUID()
    var name: String = ""
    var colorHex: String = "#6C5CE7"
    var sortOrder: Int = 0
    var createdAt: Date = Date()

    init(name: String, colorHex: String = "#6C5CE7", sortOrder: Int = 0) {
        self.id = UUID()
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.createdAt = Date()
    }
}
