import SwiftData
import SwiftUI

/// 按条目 ID 重新读取，每次结算、撤销、分组和换图后都展示账本的最新结果。
struct BusinessDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @Query private var items: [AssetAccount]
    @Query private var records: [BalanceRecord]
    @Query private var events: [BusinessEvent]
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @State private var editing = false
    @State private var settling = false
    @State private var moving = false
    @State private var editingCard = false
    @State private var undoEvent: BusinessEvent?
    @State private var error: String?

    init(itemID: UUID) {
        _items = Query(filter: #Predicate<AssetAccount> { $0.id == itemID })
        _records = Query(
            filter: #Predicate<BalanceRecord> { $0.accountID == itemID },
            sort: \BalanceRecord.date, order: .reverse
        )
        _events = Query(
            filter: #Predicate<BusinessEvent> { $0.itemID == itemID },
            sort: \BusinessEvent.createdAt, order: .reverse
        )
    }

    var body: some View {
        Group {
            if let item = items.first, items.count == 1, !item.isArchived || item.disposedAt != nil {
                detail(item)
            } else {
                ContentUnavailableView("明细已归档或不可用", systemImage: "archivebox")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .appScreenBackground()
        .alert("无法完成操作", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func detail(_ item: AssetAccount) -> some View {
        ScrollView {
            VStack(spacing: 19) {
                header(item)
                info(item)
                if CardAccountRules.supportsArtwork(item) {
                    Button { editingCard = true } label: {
                        VStack {
                            CardArtworkPreview(artworkID: item.artworkID, institution: item.counterparty ?? "")
                            Label("查看或更换卡面", systemImage: "camera").appFont(15)
                        }
                    }
                    .buttonStyle(.plain)
                }
                if !records.isEmpty { history(item) }
            }
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
        .navigationTitle(item.category == .receivable ? "应收详情" : item.category == .liability ? "负债详情" : "资产详情")
        .toolbar {
            if !item.isArchived {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("编辑明细") { editing = true }
                        if item.category == .fixed {
                            Button("移动分类") { moving = true }
                            Button("处置资产", role: .destructive) { settling = true }
                        } else {
                            Button("仅校准未结金额") { editing = true }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("更多操作")
                }
            }
        }
        .safeAreaInset(edge: .bottom) { action(item) }
        .sheet(isPresented: $editing) {
            AccountEditorView(category: item.category, account: item)
        }
        .sheet(isPresented: $settling) { BusinessSettlementView(item: item) }
        .sheet(isPresented: $moving) {
            AssetMoveView(item: item) { dismiss() }
        }
        .sheet(isPresented: $editingCard) { CardArtworkEditor(account: item) }
        .confirmationDialog(
            "撤销这次\(undoEvent?.title ?? "变动")？相关金额会一起回退。",
            isPresented: Binding(get: { undoEvent != nil }, set: { if !$0 { undoEvent = nil } }),
            titleVisibility: .visible, presenting: undoEvent
        ) { event in
            Button("确认撤销", role: .destructive) {
                do { try BusinessLedger.undo(event.id, in: context.container) }
                catch { self.error = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: item.isArchived) { _, archived in
            if archived && item.disposedAt == nil { dismiss() }
        }
    }

    private func header(_ item: AssetAccount) -> some View {
        let fixed = item.category == .fixed
        let caption = fixed ? "当前估值" : item.category == .liability ? "剩余待还" : "剩余待收"
        return VStack(spacing: 8) {
            BusinessSymbol(symbol: item.symbolName)
            Text(item.businessTitle)
                .appFont(25, weight: .bold)
                .foregroundStyle(Color.appPrimaryText)
            if let subtitle = fixed ? item.fixedTypeName : (item.counterparty == nil ? "往来人待核对" : item.name) {
                Text(subtitle).appFont(15).foregroundStyle(Color.appSecondaryText)
            }
            Text(item.disposedAt == nil ? caption : "已处置")
                .appFont(13)
                .foregroundStyle(Color.appSecondaryText)
                .padding(.top, 24)
            AmountText(value: item.balance, size: 33, hidden: hidden)
            if item.overdue { Text("已逾期").appFont(13).foregroundStyle(Color.appNegative) }
        }
        .multilineTextAlignment(.center)
    }

    private func info(_ item: AssetAccount) -> some View {
        BusinessPanel {
            if item.category == .fixed {
                if let price = item.fixedPurchasePrice {
                    BusinessRow(title: "购入价") { AmountText(value: price, size: 16, hidden: hidden) }
                    Divider()
                }
                if let date = item.fixedPurchaseDate {
                    BusinessRow(title: "购入日期", symbol: "calendar") { dateLabel(date) }
                    Divider()
                }
                if let disposed = item.disposedAt {
                    BusinessRow(title: "处置日期", symbol: "archivebox") { dateLabel(disposed) }
                }
            } else {
                BusinessRow(title: item.category == .liability ? "借款日" : "发生日", symbol: "calendar") {
                    dateLabel(item.occurrenceDate)
                }
                Divider()
                BusinessRow(title: item.category == .liability ? "到期日" : "约定收款日") {
                    if let day = item.dueDayOfMonth { Text("每月 \(day) 日") }
                    else { dateLabel(item.dueDate) }
                }
                Divider()
            }
            if let scope = item.groupScope, !item.isArchived {
                ScopedGroupPicker(scope: scope, selection: Binding(get: { item.groupID }, set: { id in
                    do {
                        try AssetOrganization.assignGroup(id, to: item, in: context)
                        try context.save()
                    } catch {
                        context.rollback()
                        self.error = error.localizedDescription
                    }
                }))
                .frame(minHeight: 56)
            }
            if !item.note.isEmpty {
                Divider()
                BusinessRow(title: "备注") { Text(item.note) }
            }
        }
    }

    private func dateLabel(_ date: Date?) -> some View {
        Text(date?.formatted(date: .abbreviated, time: .omitted) ?? "未设置")
            .foregroundStyle(Color.appSecondaryText)
    }

    private func history(_ item: AssetAccount) -> some View {
        BusinessPanel(title: item.category == .fixed ? "估值与处置记录" : "往来记录") {
            ForEach(records) { record in
                let event = events.first { $0.id == record.transferGroupID }
                historyRow(record, event: event)
                if record.id != records.last?.id { Divider() }
            }
        }
    }

    private func historyRow(_ record: BalanceRecord, event: BusinessEvent?) -> some View {
        let principal = event.map { Double($0.principalCents) / 100 } ?? record.delta
        return VStack(alignment: .leading, spacing: 6) {
            ValueRow(
                label: Text(event?.title ?? (record.note.isEmpty ? record.accountName : record.note))
                    .appFont(15, weight: .medium),
                value: AmountText(value: principal, size: 16, weight: .medium, hidden: hidden, signed: event == nil)
            )
            HStack {
                dateLabel(record.date)
                if let event {
                    if !event.cashName.isEmpty { Text(event.cashName) }
                    Spacer()
                    if event.reversedAt != nil {
                        Text("已撤销")
                    } else if event.id == events.first(where: { $0.reversedAt == nil })?.id {
                        Button("撤销") { undoEvent = event }
                            .foregroundStyle(accent)
                            .frame(minHeight: 38)
                            .accessibilityLabel("撤销" + event.title)
                    }
                }
            }
            .appFont(13)
            .foregroundStyle(Color.appSecondaryText)
            if let event {
                if event.interestCents != 0 {
                    HStack {
                        Text("利息")
                        AmountText(value: Double(event.interestCents) / 100, size: 14, weight: .medium, hidden: hidden)
                    }
                    .appFont(14)
                }
                if !event.note.isEmpty { Text(event.note).appFont(13).foregroundStyle(Color.appSecondaryText) }
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder private func action(_ item: AssetAccount) -> some View {
        if !item.isArchived {
            if item.category == .fixed {
                BusinessPrimaryButton(title: "更新估值") { editing = true }
            } else if item.balance > 0 {
                BusinessPrimaryButton(title: item.category == .liability ? "记录还款" : "记录收款") { settling = true }
            } else {
                Text("已结清").appFont(16).foregroundStyle(Color.appSecondaryText).padding()
            }
        }
    }
}
