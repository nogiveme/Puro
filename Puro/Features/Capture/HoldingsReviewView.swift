import SwiftUI
import SwiftData

struct HoldingsReviewView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(\.scenePhase) private var phase
    @Query(sort: \InvestmentAccount.sortOrder) private var brokers: [InvestmentAccount]
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @State private var revealed = false
    @State private var input: HoldingsInput
    @State private var preview: HoldingsPlan?
    @State private var error: String?
    private let onCommitted: () -> Void

    init(drafts: [CaptureDraft], onCommitted: @escaping () -> Void) {
        _input = State(initialValue: HoldingsInput(drafts: drafts))
        self.onCommitted = onCommitted
    }

    private var funds: [AssetAccount] {
        accounts.filter { !$0.isArchived && $0.categoryRaw == AssetCategory.liquid.rawValue }
    }

    var body: some View {
        Group {
            if hidden && !revealed {
                Button("临时显示本次持仓并核对") { revealed = true }
            } else {
                Form {
                    accountSection
                    holdingsSection
                    totalsSection
                    cashSection
                    transferSection
                    Section {
                        Button("预览账户变化") {
                            do {
                                preview = try HoldingsImport.preview(input, accounts: accounts, brokers: brokers)
                            } catch { self.error = error.localizedDescription }
                        }
                    } footer: {
                        Text("本次仅核对实际持有的数量和人民币价值。不会根据差额生成买卖、清仓或收入。")
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle("核对持仓")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase) { _, value in
            if value != .active {
                preview = nil
                revealed = false
            }
        }
        .tint(accent)
        .alert("还需核对", isPresented: .constant(error != nil)) {
            Button("知道了") { error = nil }
        } message: { Text(error ?? "") }
        .sheet(item: $preview) { plan in
            HoldingsConfirmation(plan: plan) {
                guard phase == .active else { throw HoldingsIssue("请解锁后重新核对。") }
                return try HoldingsImport.commit(input, expected: plan, container: context.container)
            } finish: {
                preview = nil
                onCommitted()
            }
            .environment(\.reviewingAmounts, revealed && phase == .active)
        }
    }

    private var accountSection: some View {
        Section {
            Picker("投资账户", selection: $input.destination) {
                Text("请选择").tag(HoldingsInput.Destination.unselected)
                ForEach(brokers) { broker in
                    Text(broker.name).tag(HoldingsInput.Destination.existing(broker.id))
                }
                Text("默认账户").tag(HoldingsInput.Destination.unassigned)
                Text("新建投资账户").tag(HoldingsInput.Destination.create)
            }
            .onChange(of: input.destination) {
                input.cash = .unselected
                input.bankID = nil
            }
            if input.destination == .create {
                TextField("投资账户名称，例如华泰证券", text: $input.brokerName)
            }
            DatePicker("持仓时点", selection: $input.observedAt, in: ...Date())
        } header: {
            Text("已合并 \(input.sourceIDs.count) 屏 · \(input.rows.count) 条持仓")
        } footer: {
            Text("时间预填为识别时间。请确认截图属于同一账户、同一时点，旧图需改为实际时间。")
        }
    }

    private var holdingsSection: some View {
        Section {
            ForEach(Array(input.warnings.enumerated()), id: \.offset) { _, warning in
                Text(warning).appFont(.footnote).foregroundStyle(.secondary)
            }
            if input.overlapCount > 0 {
                Text("已合并 \(input.overlapCount) 行相同持仓").appFont(.footnote)
            }
            ForEach($input.rows) { $row in
                HoldingRowEditor(row: $row, accounts: accounts)
            }
            .onDelete { input.rows.remove(atOffsets: $0) }
            Button {
                input.rows.append(HoldingInput(page: 0))
            } label: {
                Label("补一行持仓", systemImage: "plus")
            }
        } header: {
            Text("沪深 A 股与场内 ETF")
        } footer: {
            Text("展开核对或修改。左滑移除重复行只影响本次清单。单位为股、份和人民币元。")
        }
    }

    private var totalsSection: some View {
        let values = input.rows.compactMap { try? $0.validated().value }
        return Section {
            LabeledContent("已核对格式 \(values.count)/\(input.rows.count) 行",
                           value: MoneyFormat.currency(values.reduce(0, +), decimals: true))
            HoldingNumberField(title: "证券市值", text: $input.securities)
            HoldingNumberField(title: "资金余额", text: $input.money)
            HoldingNumberField(title: "总资产", text: $input.total)
        } header: {
            Text("核对截图合计")
        } footer: {
            Text("没有显示的合计请留空。资金余额不能填可用、可取或购买力。若合计不符，先补齐缺页。")
        }
    }

    private var cashSection: some View {
        Section {
            Picker("现金与旧总额", selection: $input.cash) {
                Text("请选择").tag(HoldingsInput.Cash.unselected)
                Text("已在账外核对，仅记持仓").tag(HoldingsInput.Cash.none)
                Text("新增券商现金").tag(HoldingsInput.Cash.create)
                ForEach(funds) { fund in
                    Text("核对现金 · \(fund.name) · \(MoneyFormat.currency(fund.balance))")
                        .tag(HoldingsInput.Cash.existing(fund.id))
                }
                ForEach(funds.filter { $0.investmentAccountID == nil && $0.holdingCheckedAt == nil }) { fund in
                    Text("拆分总额 · \(fund.name) · \(MoneyFormat.currency(fund.balance))")
                        .tag(HoldingsInput.Cash.split(fund.id))
                }
            }
            .onChange(of: input.cash) { input.redundantTotalID = nil }
            if case .existing(let cashID) = input.cash {
                Picker("额外重复的总额", selection: $input.redundantTotalID) {
                    Text("没有").tag(UUID?.none)
                    ForEach(funds.filter {
                        $0.id != cashID && $0.investmentAccountID == nil && $0.holdingCheckedAt == nil
                    }) { fund in
                        Text("清零并归档 · \(fund.name) · \(MoneyFormat.currency(fund.balance))")
                            .tag(Optional(fund.id))
                    }
                }
            }
            if case .split = input.cash {
                Text("这笔旧总额将改为券商现金，持仓独立计值。务必核对原总额只包含本次持仓与现金。")
                    .appFont(.footnote)
            }
        } header: {
            Text("已有证券资产怎样记过？")
        } footer: {
            Text("只记过券商总额时选「拆分总额」。若旧总额或其他账户仍含本次资产，请先处理重复项。不要用日常银行卡替代券商现金。")
        }
    }

    private var transferSection: some View {
        Section {
            Picker("银行转出", selection: $input.bankID) {
                Text("无需再扣").tag(UUID?.none)
                ForEach(funds.filter { $0.investmentAccountID == nil && $0.holdingCheckedAt == nil }) { fund in
                    Text(fund.name).tag(Optional(fund.id))
                }
            }
            if input.bankID != nil {
                HoldingNumberField(title: "未记转出金额", text: $input.transfer)
            }
        } header: {
            Text("另有未记的银证转账？")
        } footer: {
            Text("只有银行尚未扣账且有转账凭证时才填写。已记转出或已校准银行余额时，请选「无需再扣」。")
        }
    }
}

extension HoldingsPlan: Identifiable {
    var id: UUID { requestID }
}

private struct HoldingNumberField: View {
    let title: String
    @Binding var text: String

    var body: some View {
        LabeledContent(title) {
            TextField("未提供", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .appNumber(.row)
        }
    }
}

private struct HoldingRowEditor: View {
    @Binding var row: HoldingInput
    let accounts: [AssetAccount]
    @State private var searching = false
    @State private var results: [InstrumentSuggestion] = []
    @State private var searchMessage = ""

    private var candidates: [String] {
        Set(accounts.filter {
            $0.category == .investment && $0.name == row.name &&
            $0.usesExchangeQuotes && HoldingsMarket.supports($0.ticker)
        }.map(\.ticker)).sorted()
    }

    var body: some View {
        DisclosureGroup {
            TextField("证券名称", text: $row.name)
            TextField("六位证券代码", text: $row.ticker)
                .keyboardType(.numberPad)
            if row.ticker.isEmpty {
                ForEach(candidates, id: \.self) { code in
                    Button("使用账本中同名标的 · \(code)") { row.ticker = code }
                }
            }
            search
            HoldingNumberField(title: "持仓数量", text: $row.shares)
            HoldingNumberField(title: "现价", text: $row.price)
            HoldingNumberField(title: "市值", text: $row.value)
            HoldingNumberField(title: "成本单价", text: $row.costPrice)
            HoldingNumberField(title: "总成本（优先）", text: $row.totalCost)
            if !row.warning.isEmpty {
                Text("原图提示 · \(row.warning)").appFont(.footnote).foregroundStyle(.secondary)
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(row.name.isEmpty ? "待补名称" : row.name)  \(row.ticker)")
                if let values = try? row.validated() {
                    Text("\(row.shares) 股 / 份 · \(MoneyFormat.currency(values.value, decimals: true))")
                        .appNumber(.subtotal)
                } else {
                    Text("待核对数量、代码或价格").foregroundStyle(.orange).appFont(.footnote)
                }
                if row.page > 0 {
                    Text("第 \(row.page) 屏").appFont(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var search: some View {
        Button("联网搜索标的（仅发送名称）") {
            let query = row.name
            guard !query.isEmpty else { return }
            searching = true
            Task {
                defer { searching = false }
                let found = try? await QuoteService().searchInstruments(keyword: query)
                guard query == row.name else { return }
                results = (found ?? []).filter { $0.kind == .stock && HoldingsMarket.supports($0.code) }
                searchMessage = results.isEmpty ? "无可用结果，请手动补码。" : ""
            }
        }
        .disabled(searching || row.name.isEmpty)
        ForEach(results) { suggestion in
            Button("\(suggestion.name) · \(suggestion.code) · \(suggestion.marketLabel)") {
                row.name = suggestion.name
                row.ticker = suggestion.code
                results.removeAll()
            }
        }
        if !searchMessage.isEmpty { Text(searchMessage).appFont(.footnote) }
    }
}

private struct HoldingsConfirmation: View {
    let plan: HoldingsPlan
    let commit: () throws -> Int
    let finish: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var verified = false
    @State private var message: String?
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Form {
                HoldingsDiff(plan: plan)
                Section {
                    Toggle("已核对账户、时点、资金来源及重复资产", isOn: $verified)
                    Button(plan.changed.isEmpty ? "确认无变化" : "确认更新 \(plan.changed.count) 项") {
                        do {
                            let count = try commit()
                            message = count == 0 ? "没有新增变动" : "已更新 \(count) 项"
                            saved = true
                        } catch { message = error.localizedDescription }
                    }
                    .disabled(!verified || saved)
                }
            }
            .navigationTitle("确认资产变化")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("返回修改") { dismiss() } }
            }
            .alert(saved ? "核对完成" : "未保存", isPresented: .constant(message != nil)) {
                Button("知道了") {
                    message = nil
                    if saved { finish() } else { dismiss() }
                }
            } message: { Text(message ?? "") }
        }
    }
}

private struct HoldingsDiff: View {
    let plan: HoldingsPlan

    var body: some View {
        Section {
            LabeledContent("投资账户", value: plan.title)
            LabeledContent("持仓时点", value: plan.observedAt.formatted(date: .numeric, time: .shortened))
            LabeledContent("净资产变化") {
                Text(MoneyFormat.currency(plan.delta, signed: true, decimals: true)).privateAmount()
            }
            if !plan.newerPrices.isEmpty {
                Text("已用较新的行情重新估值 · " + plan.newerPrices.joined(separator: "、"))
                    .appFont(.footnote)
            }
            ForEach(plan.notices.indices, id: \.self) { i in
                Text(plan.notices[i]).appFont(.footnote).foregroundStyle(.orange)
            }
        } footer: {
            Text("净值差额含资产补录、估值和校准。不会计入消费或投资收益。")
        }
        Section("账户变化 · 人民币") {
            ForEach(plan.changed) { change in
                let item = change.after
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(item.name)  \(item.ticker)").appFont(.listTitle)
                    if item.archived { Text("将清零并归档此重复总额").foregroundStyle(.orange) }
                    if let old = change.before, old.name != item.name {
                        Text("原条目 · \(old.name)").foregroundStyle(.secondary)
                    }
                    HStack(spacing: 5) {
                        if let old = change.before {
                            Text(MoneyFormat.currency(old.balance, decimals: true)).privateAmount()
                        } else {
                            Text("新增")
                        }
                        Text("→")
                        Text(MoneyFormat.currency(item.balance, decimals: true)).privateAmount()
                    }
                    .appNumber(.row)
                    if item.category == .investment {
                        let cost = item.status == "unknown" || (item.status.isEmpty && item.cost == 0)
                            ? "待补" : MoneyFormat.currency(item.cost, decimals: true)
                        HStack(spacing: 5) {
                            Text("持仓")
                            Text(MoneyFormat.grouped(change.before?.quantity ?? 0)).privateAmount(width: 54)
                            Text("→")
                            Text(MoneyFormat.grouped(item.quantity)).privateAmount(width: 54)
                        }
                        .appFont(.footnote).foregroundStyle(.secondary)
                        LabeledContent(item.status == "estimated" ? "推算总成本" : "总成本") {
                            Text(cost).privateAmount()
                        }
                        .appFont(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            let unchanged = plan.changes.filter { !$0.modified }
            if !unchanged.isEmpty {
                DisclosureGroup("未变化 · \(unchanged.count) 项") {
                    ForEach(unchanged) { change in Text(change.after.name) }
                }
            }
        }
    }
}

struct HoldingsHistoryView: View {
    @Query(sort: \HoldingsBatch.createdAt, order: .reverse) private var batches: [HoldingsBatch]
    @Environment(\.modelContext) private var context
    @State private var undoID: UUID?
    @State private var error: String?

    var body: some View {
        List {
            if batches.isEmpty {
                ContentUnavailableView("暂无持仓核对记录", systemImage: "doc.text.magnifyingglass")
            }
            ForEach(batches) { batch in
                if let plan = try? batch.decoded() {
                    Section {
                        HStack {
                            Text(plan.title)
                            Spacer()
                            Text(batch.createdAt, style: .date)
                        }
                        DisclosureGroup("查看核对明细") {
                            HoldingsDiff(plan: plan)
                        }
                        if batch.undoneAt == nil {
                            Button("撤销这批变动", role: .destructive) { undoID = batch.id }
                        } else {
                            Text("已撤销").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("持仓核对历史")
        .confirmationDialog("将恢复原金额并归档本批新增的条目，保留流水和投资账户。",
                            isPresented: .constant(undoID != nil), titleVisibility: .visible) {
            Button("撤销变动", role: .destructive) {
                guard let id = undoID else { return }
                undoID = nil
                do { try HoldingsImport.undo(id, container: context.container) }
                catch { self.error = error.localizedDescription }
            }
            Button("取消", role: .cancel) { undoID = nil }
        }
        .alert("无法撤销", isPresented: .constant(error != nil)) {
            Button("知道了") { error = nil }
        } message: { Text(error ?? "") }
    }
}
