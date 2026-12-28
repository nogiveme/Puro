import SwiftData
import SwiftUI

struct BusinessSettlementView: View {
    let item: AssetAccount
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @State private var original: BusinessDraft
    @State private var principal: String = ""
    @State private var interest: String = ""
    @State private var note = ""
    @State private var cashID: UUID?
    @State private var error: String?
    @State private var confirmDisposal = false

    init(item: AssetAccount) {
        self.item = item
        _original = State(initialValue: BusinessDraft(category: item.category, item: item))
    }

    private var disposal: Bool { original.category == .fixed }
    private var debt: Bool { original.category == .liability }
    private var title: String { disposal ? "处置资产" : debt ? "还款" : "收款" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 8) {
                        Text(item.businessTitle).appFont(.title)
                        Text(item.name).appFont(.subheadline).foregroundStyle(Color.appSecondaryText)
                        HStack {
                            Text(disposal ? "当前估值" : debt ? "待还" : "待收").appFont(.subheadline)
                            AmountText(value: item.balance, style: .row, hidden: hidden)
                        }
                    }
                    .foregroundStyle(Color.appPrimaryText)
                    BusinessPanel {
                        BusinessAmountField(title: disposal ? "成交金额" : debt ? "归还本金" : "收款本金", text: $principal)
                        if !disposal {
                            Divider()
                            BusinessAmountField(title: debt ? "另付利息" : "另收利息", text: $interest, optional: true)
                        }
                        if !disposal || (try? BusinessMovement.cents(principal)) != 0 {
                            Divider()
                            BusinessCashPicker(paying: debt, selection: $cashID)
                        }
                        Divider()
                        BusinessField(title: "备注", placeholder: "选填", text: $note)
                    }
                    if !disposal {
                        Button("填入全部本金") { principal = original.balance }
                            .appFont(.subheadline)
                    }
                    summary
                    if let error { Text(error).appFont(.subheadline).foregroundStyle(Color.appNegative) }
                }
                .padding(Theme.Spacing.screen)
            }
            .scrollDismissesKeyboard(.interactively)
            .appScreenBackground()
            .navigationTitle(disposal ? title : "记录" + title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                BusinessPrimaryButton(title: "确认" + title) {
                    if disposal { confirmDisposal = true } else { save() }
                }
            }
            .confirmationDialog("完成处置后，物品不再计入资产。成交款将计入所选资金。", isPresented: $confirmDisposal, titleVisibility: .visible) {
                Button("确认处置", role: .destructive) { save() }
                Button("取消", role: .cancel) {}
            }
        }
        .tint(accent)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(disposal ? "无偿处置请填 0。处置后保留历史估值，关联自动记账将暂停。"
                : debt ? "本金抵扣待还金额，利息另外计入支出。" : "本金抵扣待收金额，利息另外计入收入。")
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            if let movement = try? movement() {
                if !disposal {
                    HStack {
                        Text(debt ? "剩余待还" : "剩余待收")
                        Spacer()
                        AmountText(value: item.balance + Double(movement.itemDelta) / 100, style: .row, hidden: hidden)
                    }
                }
                HStack {
                    Text(debt ? "实际付款" : "实际收款")
                    Spacer()
                    AmountText(value: abs(Double(movement.cashDelta) / 100), style: .row, hidden: hidden)
                }
            }
        }
        .appFont(.subheadline)
        .foregroundStyle(Color.appPrimaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func movement() throws -> BusinessMovement {
        try BusinessMovement(
            action: disposal ? .sell : debt ? .repay : .collect,
            outstanding: PaymentAmount.cents(item.balance), principal: BusinessMovement.cents(principal),
            interest: interest.isEmpty ? 0 : BusinessMovement.cents(interest)
        )
    }

    private func save() {
        do {
            let amount = try movement()
            try BusinessLedger.settle(
                original, principal: amount.principal, interest: amount.interest, cashID: cashID,
                note: note, in: context.container
            )
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct AssetMoveView: View {
    let item: AssetAccount
    let complete: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Query(sort: \CustomAssetCategory.sortOrder) private var categories: [CustomAssetCategory]
    @Query private var accounts: [AssetAccount]
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @State private var original: BusinessDraft
    @State private var targetID: UUID?
    @State private var groupID: UUID?
    @State private var error: String?

    init(item: AssetAccount, complete: @escaping () -> Void) {
        self.item = item
        self.complete = complete
        _original = State(initialValue: BusinessDraft(category: item.category, item: item))
        _targetID = State(initialValue: item.customCategoryID)
    }

    private func title(_ id: UUID?) -> String {
        guard let id else { return "固定资产" }
        return categories.first(where: { $0.id == id })?.name ?? "待同步分类"
    }

    private func total(_ id: UUID?) -> Double {
        accounts.filter { !$0.isArchived && $0.category == .fixed && $0.customCategoryID == id }
            .reduce(0) { $0 + $1.balance }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    BusinessPanel(title: item.name) {
                        BusinessRow(title: "原分类") { Text(title(original.customCategoryID)) }
                        Divider()
                        BusinessRow(title: "移动到") {
                            Picker("目标分类", selection: $targetID) {
                                Text("固定资产").tag(UUID?.none)
                                ForEach(categories.filter { !$0.isArchived }) { entry in
                                    Text(entry.name).tag(Optional(entry.id))
                                }
                            }
                            .labelsHidden()
                            .onChange(of: targetID) { _, _ in groupID = nil }
                        }
                        Divider()
                        ScopedGroupPicker(
                            scope: GroupScope(category: .fixed, customCategoryID: targetID),
                            selection: $groupID
                        )
                    }
                    if targetID != original.customCategoryID {
                        BusinessPanel(title: "移动后的分类合计") {
                            BusinessRow(title: title(original.customCategoryID)) {
                                AmountText(value: total(original.customCategoryID) - item.balance, style: .row, hidden: hidden)
                            }
                            Divider()
                            BusinessRow(title: title(targetID)) {
                                AmountText(value: total(targetID) + item.balance, style: .row, hidden: hidden)
                            }
                        }
                        Text("保留原物品与估值记录，净资产保持不变。请重新核对与此物品相关的自动记账规则。")
                            .appFont(.footnote)
                            .foregroundStyle(Color.appSecondaryText)
                    } else {
                        Text("请选择其他分类。可在首页新建资产类型。").appFont(.subheadline)
                    }
                    if let error { Text(error).appFont(.footnote).foregroundStyle(Color.appNegative) }
                }
                .padding(Theme.Spacing.screen)
            }
            .appScreenBackground()
            .navigationTitle("移动分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                BusinessPrimaryButton(title: "确认移动", action: move)
                    .disabled(targetID == original.customCategoryID)
                    .opacity(targetID == original.customCategoryID ? 0.4 : 1)
            }
        }
        .tint(accent)
    }

    private func move() {
        do {
            try BusinessLedger.move(original, to: targetID, groupID: groupID, in: context.container)
            dismiss()
            complete()
        } catch { self.error = error.localizedDescription }
    }
}
