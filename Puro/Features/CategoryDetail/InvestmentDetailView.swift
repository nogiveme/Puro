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
                        SettingsRow(symbol: "building.columns", title: "所属账户") {
                            Text(account.investmentAccountName.isEmpty ? "默认账户" : account.investmentAccountName)
                                .appFont(.subheadline)
                                .foregroundStyle(Color.appSecondaryText)
                        }
                        SettingsDivider()
                        SettingsRow(symbol: "folder", title: "分组") {
                            Text(account.groupName.isEmpty ? "未分组" : account.groupName)
                                .appFont(.subheadline)
                                .foregroundStyle(Color.appSecondaryText)
                        }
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
        .navigationTitle("持仓详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let account {
                    Button {
                        editorTarget = AccountEditorTarget(category: .investment, account: account)
                    } label: {
                        Image(systemName: "pencil").appSymbol(.toolbar)
                    }
                    .accessibilityLabel("编辑持仓")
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
            Text(account.name)
                .appFont(.sectionTitle)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(account.ticker.isEmpty ? account.subType.title : "\(account.ticker) · \(account.subType.title)")
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            AmountText(value: account.balance, style: .hero, hidden: amountsHidden)
            if account.holdingCheckedAt == nil || account.quoteFetchedAt != nil {
                ChangeChip(text: MoneyFormat.percent(account.dayChangePercent), tint: tint)
            }
            if let checked = account.holdingCheckedAt {
                Text("持仓核对 " + checked.formatted(date: .numeric, time: .shortened))
                    .appFont(.footnote).foregroundStyle(Color.appSecondaryText)
            }
            if let fetched = account.quoteFetchedAt {
                Text("行情刷新 " + fetched.formatted(date: .numeric, time: .shortened))
                    .appFont(.footnote).foregroundStyle(Color.appSecondaryText)
            }
            if let quote = quoteStore.quote(for: account) {
                HStack(spacing: 4) {
                    Text("现价")
                    Text(money.unitPrice(quote.price, isFund: account.subType == .fund))
                        .privateAmount(width: 64, alignment: .leading)
                }
                .appNumber(.secondary)
                .foregroundStyle(Color.appSecondaryText)
            }
            if let points = quoteStore.quote(for: account)?.sparkline, points.count > 1 {
                SparklineView(points: points, color: amountsHidden ? .appSecondaryText : tint, size: CGSize(width: 200, height: 56))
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
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            Text(value)
                .appNumber(.subtotal)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .privateAmount(width: 64, alignment: .leading)
        }
    }

    private func position(_ account: AssetAccount) -> some View {
        let rows: [(String, String)] = {
            guard account.shares > 0 else {
                return [("当前市值", money.formatted(account.balance))]
            }
            let costPrice = account.costBasis / account.shares
            let currentPrice = account.balance / account.shares
            return [
                ("成本单价", account.hasKnownCost ? money.unitPrice(costPrice, isFund: account.subType == .fund) : "待补"),
                ("当前单价", money.unitPrice(currentPrice, isFund: account.subType == .fund)),
                ("盈亏比例", MoneyFormat.holdingReturn(account.holdingReturnPercent)),
                ("当前市值", money.formatted(account.balance)),
            ]
        }()

        return SectionCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    ValueRow(
                        label: Text(rows[index].0)
                            .appFont(.subheadline)
                            .foregroundStyle(Color.appSecondaryText),
                        value: Text(rows[index].1)
                            .privateAmount()
                            .appNumber(.subtotal)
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
