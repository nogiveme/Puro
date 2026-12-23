import SwiftUI
import SwiftData

/// 屏 2（深色稿）：资产分配色块图。
struct AllocationView: View {
    var embedded: Bool = false
    var onOpenCategory: ((AssetCategory) -> Void)? = nil
    var onOpenHolding: ((UUID) -> Void)? = nil

    @Environment(AppRouter.self) private var router
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]

    @State private var mode: AllocationMode = .assets

    enum AllocationMode: String, CaseIterable, Hashable {
        case assets
        case portfolio

        var title: String {
            switch self {
            case .assets: "总资产"
            case .portfolio: "投资组合"
            }
        }
    }

    private var activeAccounts: [AssetAccount] {
        accounts.filter { !$0.isArchived }
    }

    private var summary: PortfolioSummary {
        LedgerEngine.summary(accounts: activeAccounts, snapshots: [])
    }

    private var investments: [AssetAccount] {
        activeAccounts
            .filter { $0.category == .investment }
            .sorted { $0.balance > $1.balance }
    }

    private var entries: [TreemapEntry] {
        switch mode {
        case .assets:
            let summary = self.summary
            return AssetCategory.allCases.compactMap { category in
                let total = summary.total(for: category)
                guard total > 0 else { return nil }
                return TreemapEntry(
                    id: category.rawValue,
                    label: "\(category.title) \(MoneyFormat.sharePercent(summary.share(for: category)))",
                    amount: total,
                    palette: category.palette
                )
            }
        case .portfolio:
            let investments = self.investments
            let investmentTotal = investments.reduce(0) { $0 + $1.balance }
            return investments.enumerated().map { index, account in
                let share = investmentTotal > 0 ? account.balance / investmentTotal : 0
                return TreemapEntry(
                    id: account.id.uuidString,
                    label: "\(account.name) \(MoneyFormat.sharePercent(share))",
                    amount: account.balance,
                    palette: AccentTheme.allCases[index % AccentTheme.allCases.count]
                )
            }
        }
    }

    var body: some View {
        if embedded {
            content
        } else {
            content
                .appScreenBackground()
                .navigationTitle("资产分配")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Color.appBackground, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationBackButton(label: "资产")
                    }
                }
        }
    }

    private var content: some View {
        let entries = self.entries
        return VStack(spacing: 14) {
            SegmentedTabs(items: AllocationMode.allCases, selection: $mode) { $0.title }

            if entries.isEmpty {
                Spacer()
                Text("暂无资产数据")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.appSecondaryText)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                TreemapView(entries: entries) { entry in
                    handleSelection(entry)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, Theme.Spacing.screen)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handleSelection(_ entry: TreemapEntry) {
        switch mode {
        case .assets:
            if let category = AssetCategory(rawValue: entry.id) {
                if let onOpenCategory {
                    onOpenCategory(category)
                } else {
                    router.push(.category(category))
                }
            }
        case .portfolio:
            if let account = investments.first(where: { $0.id.uuidString == entry.id }) {
                if let onOpenHolding {
                    onOpenHolding(account.id)
                } else {
                    router.push(.investmentDetail(account.id))
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        AllocationView()
    }
    .environment(AppRouter())
    .modelContainer(PreviewSeeder.previewContainer())
}
