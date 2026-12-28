import SwiftUI
import SwiftData

/// 单个标的的持仓成本、浮动盈亏与历史变动。
struct InvestmentDetailView: View {
    let accountID: UUID

    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Environment(\.displayCurrency) private var money
    @Environment(QuoteStore.self) private var quoteStore
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @AppStorage(SettingsKey.redUpGreenDown) private var redUpGreenDown = ChangePalette.defaultRedUpGreenDown
    @State private var editorTarget: AccountEditorTarget?

    private var account: AssetAccount? {
        accounts.first { $0.id == accountID }
    }

    var body: some View {
        ScrollView {
            if let account {
                VStack(spacing: 18) {
                    header(account)
                    SettingsCard {
                        Button { editorTarget = AccountEditorTarget(category: .investment, account: account) } label: {
                            SettingsRow(symbol: "building.columns", title: "所属账户") {
                                SettingsDisclosure(value: account.investmentAccountName.isEmpty ? "默认账户" : account.investmentAccountName)
                            }
                        }
                        .buttonStyle(.plain)
                        SettingsDivider()
                        Button { editorTarget = AccountEditorTarget(category: .investment, account: account) } label: {
                            SettingsRow(symbol: "folder", title: "分组") {
                                SettingsDisclosure(value: account.groupName.isEmpty ? "未分组" : account.groupName)
                            }
                        }
                        .buttonStyle(.plain)
                    }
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
                .appFont(12)
                .foregroundStyle(Color.appSecondaryText)
            AmountText(value: account.balance, size: 40, hidden: amountsHidden)
            if account.holdingCheckedAt == nil || account.quoteFetchedAt != nil {
                ChangeChip(text: MoneyFormat.percent(account.dayChangePercent), tint: tint)
            }
            if let checked = account.holdingCheckedAt {
                Text("持仓核对 " + checked.formatted(date: .numeric, time: .shortened))
                    .appFont(11).foregroundStyle(Color.appSecondaryText)
            }
            if let fetched = account.quoteFetchedAt {
                Text("行情刷新 " + fetched.formatted(date: .numeric, time: .shortened))
                    .appFont(11).foregroundStyle(Color.appSecondaryText)
            }
            if let quote = quoteStore.quote(for: account) {
                Text("现价 \(money.unitPrice(quote.price, isFund: account.subType == .fund))")
                    .appNumber(11, weight: .medium)
                    .foregroundStyle(Color.appSecondaryText)
            }
            if let points = quoteStore.quote(for: account)?.sparkline, points.count > 1 {
                SparklineView(points: points, color: tint, size: CGSize(width: 200, height: 56))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func metrics(_ account: AssetAccount) -> some View {
        let profitTint = ChangePalette.tint(
            for: account.profitLoss,
            redUpGreenDown: redUpGreenDown
        )
        let cost = metric(title: account.costStatusRaw == "estimated" ? "推算持仓成本" : "持仓成本",
                          value: account.hasKnownCost ? money.formatted(account.costBasis) : "待补",
                          tint: .appPrimaryText)
        let profit = metric(title: "浮动盈亏",
                            value: account.hasKnownCost ? money.formatted(account.profitLoss, signed: true) : "—",
                            tint: account.hasKnownCost ? profitTint : .appSecondaryText)
        let shares = metric(title: "持仓份额", value: MoneyFormat.grouped(account.shares), tint: .appPrimaryText)
        return SectionCard {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) {
                    cost
                    Spacer()
                    profit
                    Spacer()
                    shares
                }
                VStack(alignment: .leading, spacing: 12) {
                    cost
                    profit
                    shares
                }
            }
        }
    }

    private func metric(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .appFont(11)
                .foregroundStyle(Color.appSecondaryText)
            Text(amountsHidden ? "••••" : value)
                .appNumber(15, weight: .semibold)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func position(_ account: AssetAccount) -> some View {
        let rows: [(String, String)] = {
            guard account.shares > 0 else {
                return [("当前市值", money.formatted(account.balance))]
            }
            let costPrice = account.costBasis / account.shares
            let currentPrice = account.balance / account.shares
            let profitRatio = account.costBasis > 0
                ? account.profitLoss / account.costBasis * 100
                : 0
            return [
                ("成本单价", account.hasKnownCost ? money.unitPrice(costPrice, isFund: account.subType == .fund) : "待补"),
                ("当前单价", money.unitPrice(currentPrice, isFund: account.subType == .fund)),
                ("盈亏比例", account.hasKnownCost && account.costBasis > 0 ? MoneyFormat.percent(profitRatio) : "—"),
                ("当前市值", money.formatted(account.balance)),
            ]
        }()

        return SectionCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    ValueRow(
                        label: Text(rows[index].0)
                            .appFont(14)
                            .foregroundStyle(Color.appSecondaryText),
                        value: Text(amountsHidden ? "••••" : rows[index].1)
                            .appNumber(14, weight: .semibold)
                            .foregroundStyle(Color.appPrimaryText)
                    )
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
