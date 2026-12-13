import SwiftUI
import SwiftData

/// 屏 2（深色稿）：资产分配色块图。
struct AllocationView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.appAccent) private var accent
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

    private var investmentTotal: Double {
        investments.reduce(0) { $0 + $1.balance }
    }

    private var entries: [TreemapEntry] {
        switch mode {
        case .assets:
            return AssetCategory.allCases.compactMap { category in
                let total = summary.total(for: category)
                guard total > 0 else { return nil }
                return TreemapEntry(
                    id: category.rawValue,
                    label: "\(category.title) \(MoneyFormat.sharePercent(summary.share(for: category)))",
                    amount: total,
                    color: category.tint
                )
            }
        case .portfolio:
            return investments.enumerated().map { index, account in
                let share = investmentTotal > 0 ? account.balance / investmentTotal : 0
                return TreemapEntry(
                    id: account.id.uuidString,
                    label: "\(account.name) \(MoneyFormat.sharePercent(share))",
                    amount: account.balance,
                    color: palette[index % palette.count]
                )
            }
        }
    }

    private var palette: [Color] {
        [
            accent,
            AssetCategory.liquid.tint,
            AssetCategory.fixed.tint,
            AssetCategory.receivable.tint,
            AccentTheme.pink.color,
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                SegmentedTabs(items: AllocationMode.allCases, selection: $mode) { $0.title }

                if entries.isEmpty {
                    Text("暂无资产数据")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.appSecondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                } else {
                    TreemapView(entries: entries) { entry in
                        handleSelection(entry)
                    }
                    .frame(height: 470)
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .appScreenBackground()
        .navigationTitle("资产分配")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton()
            }
        }
    }

    private func handleSelection(_ entry: TreemapEntry) {
        switch mode {
        case .assets:
            if let category = AssetCategory(rawValue: entry.id) {
                router.push(.category(category))
            }
        case .portfolio:
            if let account = investments.first(where: { $0.id.uuidString == entry.id }) {
                router.push(.investmentDetail(account.id))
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
