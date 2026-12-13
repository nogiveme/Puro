import SwiftUI
import SwiftData

/// 单个标的的持仓成本、浮动盈亏与历史变动。
struct InvestmentDetailView: View {
    let accountID: UUID

    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Environment(QuoteStore.self) private var quoteStore
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = false
    @State private var editorTarget: AccountEditorTarget?

    private var account: AssetAccount? {
        accounts.first { $0.id == accountID }
    }

    var body: some View {
        ScrollView {
            if let account {
                VStack(spacing: 18) {
                    header(account)
                    metrics(account)
                    position(account)
                }
                .padding(.horizontal, Theme.Spacing.screen)
                .padding(.top, 8)
                .padding(.bottom, 24)
            } else {
                ContentUnavailableView(
                    "未找到持仓",
                    systemImage: "questionmark.circle",
                    description: Text("该持仓可能已被删除")
                )
                .padding(.top, 80)
            }
        }
        .scrollIndicators(.hidden)
        .appScreenBackground()
        .navigationTitle(account?.name ?? "持仓详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationBackButton(label: "投资")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        guard let current = account else { return }
                        editorTarget = AccountEditorTarget(
                            category: .investment,
                            account: current
                        )
                    } label: {
                        Label("编辑持仓", systemImage: "pencil")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.appSecondaryText)
                }
            }
        }
        .sheet(item: $editorTarget) { target in
            AccountEditorView(category: target.category, account: target.account)
                .presentationDetents([.large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
        }
    }

    private func header(_ account: AssetAccount) -> some View {
        let tint = ChangePalette.tint(
            for: account.dayChangePercent,
            redUpGreenDown: redUpGreenDown
        )
        return VStack(spacing: 8) {
            Text(account.ticker.isEmpty ? account.subType.title : "\(account.ticker) · \(account.subType.title)")
                .font(.system(size: 12))
                .foregroundStyle(Color.appSecondaryText)
            AmountText(value: account.balance, size: 40, hidden: amountsHidden)
            ChangeChip(text: MoneyFormat.percent(account.dayChangePercent), tint: tint)
            if let quote = quoteStore.quotes[account.ticker] {
                Text("现价 \(MoneyFormat.currency(quote.price, decimals: true))")
                    .font(.appNumber(11, weight: .medium))
                    .foregroundStyle(Color.appSecondaryText)
            }
            SparklineView(
                points: sparklinePoints(for: account),
                color: tint,
                size: CGSize(width: 200, height: 56)
            )
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }

    private func sparklinePoints(for account: AssetAccount) -> [Double] {
        if let quote = quoteStore.quotes[account.ticker], quote.sparkline.count > 1 {
            return quote.sparkline
        }
        return SparklineSeries.points(
            ticker: account.ticker,
            changePercent: account.dayChangePercent,
            count: 24
        )
    }

    private func metrics(_ account: AssetAccount) -> some View {
        let profitTint = ChangePalette.tint(
            for: account.profitLoss,
            redUpGreenDown: redUpGreenDown
        )
        return SectionCard {
            HStack(alignment: .top) {
                metric(title: "持仓成本", value: MoneyFormat.currency(account.costBasis), tint: Color.appPrimaryText)
                Spacer()
                metric(title: "浮动盈亏", value: MoneyFormat.currency(account.profitLoss, signed: true), tint: profitTint)
                Spacer()
                metric(title: "持仓份额", value: MoneyFormat.grouped(account.shares), tint: Color.appPrimaryText)
            }
        }
    }

    private func metric(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Color.appSecondaryText)
            Text(amountsHidden ? "••••" : value)
                .font(.appNumber(15, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func position(_ account: AssetAccount) -> some View {
        let rows: [(String, String)] = {
            guard account.shares > 0 else {
                return [("当前市值", MoneyFormat.currency(account.balance))]
            }
            let costPrice = account.costBasis / account.shares
            let currentPrice = account.balance / account.shares
            let profitRatio = account.costBasis > 0
                ? account.profitLoss / account.costBasis * 100
                : 0
            return [
                ("成本单价", MoneyFormat.currency(costPrice, decimals: true)),
                ("当前单价", MoneyFormat.currency(currentPrice, decimals: true)),
                ("盈亏比例", MoneyFormat.percent(profitRatio)),
                ("当前市值", MoneyFormat.currency(account.balance)),
            ]
        }()

        return SectionCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    HStack {
                        Text(rows[index].0)
                            .font(.system(size: 14))
                            .foregroundStyle(Color.appSecondaryText)
                        Spacer()
                        Text(amountsHidden ? "••••" : rows[index].1)
                            .font(.appNumber(14, weight: .semibold))
                            .foregroundStyle(Color.appPrimaryText)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    if index < rows.count - 1 {
                        Divider()
                            .overlay(Color.appStroke)
                            .padding(.leading, 14)
                    }
                }
            }
        }
    }
}
