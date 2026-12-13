import SwiftUI
import SwiftData

/// 屏 1：首页净资产总览。
struct HomeOverviewView: View {
    @Environment(AppRouter.self) private var router
    @Environment(QuoteStore.self) private var quoteStore
    @Environment(QuoteRefreshController.self) private var refreshController
    @Environment(\.appAccent) private var accent
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Query(sort: \DailySnapshot.day) private var snapshots: [DailySnapshot]
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = false
    @State private var showAllocation = false

    private var activeAccounts: [AssetAccount] {
        accounts.filter { !$0.isArchived }
    }

    private var summary: PortfolioSummary {
        LedgerEngine.summary(accounts: activeAccounts, snapshots: snapshots)
    }

    private var hasHistory: Bool { snapshots.count > 1 }

    private var changeTint: Color {
        if colorScheme == .light {
            return Color.appSecondaryText
        }
        return ChangePalette.tint(for: summary.dayChange, redUpGreenDown: redUpGreenDown)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                hero
                cards
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.top, 6)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .refreshable { [controller = refreshController] in
            await controller.refresh()
        }
        .safeAreaInset(edge: .bottom) {
            AllocationTriggerBar(segments: allocationSegments) {
                showAllocation = true
            }
        }
        .sheet(isPresented: $showAllocation) {
            NavigationStack {
                AllocationView(
                    isSheet: true,
                    onOpenCategory: { category in
                        showAllocation = false
                        router.push(.category(category))
                    },
                    onOpenHolding: { accountID in
                        showAllocation = false
                        router.push(.investmentDetail(accountID))
                    }
                )
            }
            .presentationDetents([.large])
            .presentationCornerRadius(Theme.Radius.sheet)
            .presentationBackground(Color.appBackground)
        }
        .appScreenBackground()
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text("净资产")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.appPrimaryText)

            Button {
                amountsHidden.toggle()
            } label: {
                Image(systemName: amountsHidden ? "eye.slash" : "eye")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.appTertiaryText)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(amountsHidden ? "显示金额" : "隐藏金额")

            Spacer()

            Button {
                router.push(.settings)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.appSecondaryText)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")

            Button {
                router.presentQuickAction(.updateBalance)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("记一笔")
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                router.push(.trend)
            } label: {
                AmountText(value: summary.netWorth, size: 44, hidden: amountsHidden)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看净资产走势")

            if hasHistory {
                ChangeChip(text: summary.dayChangeText, tint: changeTint)
            }
        }
    }

    // MARK: Category cards

    private var cards: some View {
        VStack(spacing: 10) {
            ForEach(AssetCategory.allCases) { category in
                Button {
                    router.push(.category(category))
                } label: {
                    CategoryCard(
                        category: category,
                        amount: summary.total(for: category),
                        share: summary.share(for: category),
                        hidden: amountsHidden
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var allocationSegments: [AllocationTriggerBar.Segment] {
        AssetCategory.allCases.map { category in
            AllocationTriggerBar.Segment(
                id: category.rawValue,
                color: category.tint,
                value: summary.total(for: category)
            )
        }
    }
}

#Preview {
    NavigationStack {
        HomeOverviewView()
    }
    .environment(AppRouter())
    .environment(QuoteStore())
    .environment(QuoteRefreshController())
    .modelContainer(PreviewSeeder.previewContainer())
}
