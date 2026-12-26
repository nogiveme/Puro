import Foundation

// MARK: - Navigation

enum Route: Hashable, Sendable {
    case category(AssetCategory)
    case investmentDetail(UUID)
    case allocation
    case trend
    case settings
    case capture
    case recurringRules
    case customCategory(UUID)
}

enum QuickActionMode: String, CaseIterable, Identifiable, Sendable {
    case updateBalance
    case transfer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .updateBalance: "更新余额"
        case .transfer: "账户转账"
        }
    }

    var symbolName: String {
        switch self {
        case .updateBalance: "square.and.pencil"
        case .transfer: "arrow.left.arrow.right"
        }
    }
}
