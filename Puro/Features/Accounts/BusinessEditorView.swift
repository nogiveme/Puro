import SwiftData
import SwiftUI

/// 固定资产和往来款共用分组控制，不复用资金账户的机构与名称字段。
struct BusinessEditorView: View {
    let item: AssetAccount?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Query private var categories: [CustomAssetCategory]
    @State private var draft: BusinessDraft
    @State private var choosingFirstType: Bool
    @State private var changingType = false
    @State private var scanner = false
    @State private var catalog = false
    @State private var showExistingCard = false
    @State private var error: String?
    @State private var confirmArchive = false
    @State private var linkedName: String?

    init(
        category: AssetCategory, item: AssetAccount?, customCategoryID: UUID? = nil,
        groupID: UUID? = nil, card: CardSelection? = nil, newCreditCard: Bool = false
    ) {
        self.item = item
        var initial = BusinessDraft(category: category, item: item, customCategoryID: customCategoryID, groupID: groupID)
        if item == nil, category == .liability, newCreditCard || card?.category == .liability {
            initial.reasonKind = .creditCard
            initial.name = ObligationKind.creditCard.title
        }
        if item == nil, category == .liability, let card, card.category == .liability {
            initial.counterparty = card.issuer
            initial.artworkID = card.artworkID
            initial.productID = card.productID
        }
        _linkedName = State(initialValue: card?.name)
        _draft = State(initialValue: initial)
        _choosingFirstType = State(initialValue: category == .fixed && item == nil && customCategoryID == nil)
    }

    private var fixed: Bool { draft.category == .fixed }
    private var debt: Bool { draft.category == .liability }
    private var custom: CustomAssetCategory? { categories.first { $0.id == draft.customCategoryID } }
    private var scope: GroupScope { GroupScope(category: draft.category, customCategoryID: draft.customCategoryID) }
    private var hasArt: Bool { item == nil ? draft.artworkID != nil : item?.artworkID != nil }
    private var title: String {
        (draft.existing ? "编辑" : "新增") + (draft.customCategoryID == nil ? draft.category.title : "明细")
    }

    var body: some View {
        if choosingFirstType {
            FixedTypePicker(selected: draft.typeName, close: { dismiss() }, choose: selectType)
        } else {
            editor
        }
    }

    private var editor: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    if fixed { fixedFields } else { obligationFields }
                    if let item {
                        if !item.institution.isEmpty && item.institution != item.fixedTypeName {
                            Text("原始信息　" + item.institution)
                                .appFont(.footnote)
                                .foregroundStyle(Color.appSecondaryText)
                        }
                        Button("归档明细", role: .destructive) { confirmArchive = true }
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(.horizontal, Theme.Spacing.screen)
                .padding(.vertical, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .appScreenBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { BusinessToolbar(save: save) }
            .sheet(isPresented: $changingType) {
                FixedTypePicker(selected: draft.typeName, close: { changingType = false }, choose: selectType)
            }
            .sheet(isPresented: $showExistingCard) {
                if let item { CardArtworkEditor(account: item) }
            }
            .fullScreenCover(isPresented: $scanner) {
                CardScannerView(
                    expectedIssuer: hasArt ? "" : draft.counterparty, kind: .credit,
                    initialMode: catalog ? .catalog : .camera, onChoose: selectCard
                )
            }
            .confirmationDialog("归档后不再计入净资产，历史记录保留。", isPresented: $confirmArchive, titleVisibility: .visible) {
                Button("归档明细", role: .destructive) { archive() }
                Button("取消", role: .cancel) {}
            }
            .alert("无法保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("知道了") { error = nil }
            } message: { Text(error ?? "") }
        }
        .tint(accent)
    }

    @ViewBuilder private var fixedFields: some View {
        BusinessSymbol(symbol: custom?.symbolName ?? draft.symbol)
            .frame(maxWidth: .infinity)
        BusinessPanel {
            if draft.customCategoryID == nil {
                Button { changingType = true } label: {
                    BusinessRow(title: "资产类型") {
                        SettingsDisclosure(value: draft.typeName.isEmpty ? "请选择" : draft.typeName)
                    }
                }
                .buttonStyle(.plain)
                Divider()
            }
            BusinessField(title: "物品名称", placeholder: "填写名称", text: $draft.name)
            Divider()
            BusinessAmountField(title: "当前估值", text: $draft.balance)
        }
        BusinessPanel(title: "其他信息") {
            groupPicker
            Divider()
            BusinessAmountField(title: "购入价", text: $draft.purchasePrice, optional: true)
            Divider()
            BusinessDateRow(title: "购入日期", date: $draft.purchaseDate)
            Divider()
            BusinessField(title: "备注", placeholder: "选填", text: $draft.note)
        }
    }

    @ViewBuilder private var obligationFields: some View {
        BusinessAmountField(title: debt ? "待还金额" : "待收金额", text: $draft.balance, large: true)
            .padding(.bottom, 6)
        BusinessPanel {
            BusinessField(title: debt ? "债权人" : "欠款人", placeholder: "姓名或单位", text: $draft.counterparty)
                .disabled(hasArt)
            Divider()
            HStack(spacing: 5) {
                BusinessField(title: "事由", placeholder: "请填写", text: $draft.name)
                Menu {
                    ForEach(ObligationKind.options(draft.category)) { kind in
                        Button {
                            setReason(kind)
                        } label: {
                            if draft.reasonKind == kind {
                                Label(kind.title, systemImage: "checkmark")
                            } else { Text(kind.title) }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .appSymbol(.disclosure)
                        .foregroundStyle(Color.appSecondaryText)
                        .frame(width: 30, height: 44)
                }
                .disabled(hasArt)
                .accessibilityLabel("选择事由类型")
                .accessibilityValue(draft.reasonKind.title)
            }
            Divider()
            groupPicker
        }
        BusinessPanel(title: "日期与备注") {
            BusinessDateRow(title: debt ? "借款日" : "发生日", date: $draft.occurrenceDate)
            Divider()
            if debt { dueDate } else { BusinessDateRow(title: "约定收款日", date: $draft.dueDate) }
            Divider()
            BusinessField(title: "备注", placeholder: "选填", text: $draft.note)
        }
        if debt { creditSection }
        VStack(alignment: .leading, spacing: 8) {
            Text(draft.sendsFunds ? (debt ? "借入的本金将计入所选资金。" : "借出或垫付的本金将从所选资金扣除。")
                : "只记录当前未结金额，不改变流动资金余额。")
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
            if !draft.existing && draft.reasonKind != .creditCard && draft.reasonKind != .huabei {
                BusinessPanel {
                    Toggle(debt ? "同时记录本次借入" : "同时记录本次借出或垫付", isOn: $draft.sendsFunds)
                        .frame(minHeight: 54)
                    if draft.sendsFunds {
                        Divider()
                        BusinessCashPicker(paying: !debt, selection: $draft.cashID)
                    }
                }
            }
        }
    }

    @ViewBuilder private var groupPicker: some View {
        ScopedGroupPicker(scope: scope, selection: Binding(
            get: { draft.groupID }, set: { draft.groupID = $0; draft.groupChosen = true }
        ))
        .frame(minHeight: 56)
        if let item, !draft.groupChosen, item.groupID == nil, !item.groupName.isEmpty {
            Text("原分组「\(item.groupName)」待确认")
                .appFont(.footnote)
                .foregroundStyle(Color.appSecondaryText)
        }
    }

    private var dueDate: some View {
        HStack(spacing: 6) {
            if let day = draft.monthlyDueDay {
                BusinessRow(title: "到期日") { Text("每月 \(day) 日") }
            } else {
                BusinessDateRow(title: "到期日", date: $draft.dueDate)
            }
            Menu {
                Button("指定日期") {
                    draft.monthlyDueDay = nil
                    draft.dueDate = draft.dueDate ?? Date()
                }
                Menu("每月到期日") {
                    ForEach(1...31, id: \.self) { day in
                        Button("每月 \(day) 日") {
                            draft.monthlyDueDay = day
                            draft.dueDate = nil
                        }
                    }
                }
                Button("清除到期日") {
                    draft.monthlyDueDay = nil
                    draft.dueDate = nil
                }
            } label: {
                Image(systemName: "calendar")
                    .frame(width: 32, height: 44)
                    .foregroundStyle(Color.appSecondaryText)
            }
            .accessibilityLabel("设置到期日")
        }
    }

    @ViewBuilder private var creditSection: some View {
        if let item {
            if CardAccountRules.supportsArtwork(item) {
                BusinessPanel(title: "信用卡欠款") {
                    Button { showExistingCard = true } label: {
                        BusinessRow(title: hasArt ? "查看或更换卡面" : "拍摄信用卡", symbol: "camera") {
                            Image(systemName: "chevron.right")
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            BusinessPanel(title: "信用卡欠款") {
                Button {
                    catalog = false
                    scanner = true
                } label: {
                    BusinessRow(title: linkedName ?? "拍摄信用卡", symbol: hasArt ? "creditcard" : "camera") {
                        SettingsDisclosure(value: hasArt ? "已匹配" : "")
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("手动查找") { catalog = true; scanner = true }
                }
                if let artworkID = draft.artworkID {
                    CardArtworkPreview(artworkID: artworkID, institution: draft.counterparty)
                    HStack {
                        Button("识别有误，重新选择") { catalog = true; scanner = true }
                        Spacer()
                        Button("移除卡面", role: .destructive) {
                            linkedName = nil
                            draft.artworkID = nil
                            draft.productID = nil
                        }
                    }
                    .appFont(.subheadline)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func selectType(_ option: FixedTypeOption) {
        if draft.name.isEmpty || draft.name == draft.typeName { draft.name = option.name }
        draft.typeName = option.name
        draft.symbol = option.symbol
        choosingFirstType = false
        changingType = false
    }

    private func setReason(_ kind: ObligationKind) {
        if draft.name.isEmpty || draft.name == draft.reasonKind.title || draft.name == "其他" {
            draft.name = kind == .other ? "" : kind.title
        }
        draft.reasonKind = kind
        if kind == .creditCard || kind == .huabei { draft.sendsFunds = false }
    }

    private func selectCard(_ card: CardSelection) {
        guard card.category == .liability, item == nil else { return }
        setReason(.creditCard)
        linkedName = card.name
        draft.counterparty = card.issuer
        draft.artworkID = card.artworkID
        draft.productID = card.productID
    }

    private func save() {
        if !fixed, draft.reasonKind == .other,
           let kind = ObligationKind.options(draft.category).first(where: { $0.title == draft.name }) {
            setReason(kind)
        }
        do {
            try BusinessLedger.save(draft, in: context.container)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func archive() {
        guard let item, draft.matches(item) else { error = BusinessError.stale.localizedDescription; return }
        do {
            try LedgerEngine.archive(account: item, context: context)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
