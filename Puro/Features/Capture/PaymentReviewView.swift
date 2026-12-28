import SwiftUI
import SwiftData

struct PaymentReviewView: View {
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    private let draft: CaptureDraft?
    private let entry: CaptureEntry?
    private let onCommitted: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Environment(\.appAccent) private var accent
    @Query(sort: \AssetAccount.sortOrder) private var accounts: [AssetAccount]
    @Query(sort: \CaptureEntry.occurredAt, order: .reverse) private var entries: [CaptureEntry]
    @Query private var postings: [CapturePosting]
    @Query(sort: \BalanceRecord.date, order: .reverse) private var records: [BalanceRecord]

    @State private var form: PaymentForm
    @State private var initialized = false
    @State private var candidateIDs: [UUID] = []
    @State private var suggestion: UUID?
    @State private var editor: AccountEditorTarget?
    @State private var errorMessage: String?
    @State private var confirmation: PaymentConfirmation?
    @State private var askUndo = false
    @State private var separate: [UUID: Set<UUID>] = [:]

    init(draft: CaptureDraft? = nil, entry: CaptureEntry? = nil, onCommitted: @escaping () -> Void) {
        self.draft = draft
        self.entry = entry
        self.onCommitted = onCommitted
        _form = State(initialValue: PaymentForm(draft: draft, entry: entry))
    }

    private var scan: PaymentScan { form.request.scan }
    private var purpose: PaymentPurpose { scan.purpose }
    private var active: [AssetAccount] {
        accounts.filter { !$0.isArchived && AssetCategory(rawValue: $0.categoryRaw) != nil }
    }
    private var paymentAccounts: [AssetCategory] {
        switch scan.funding {
        case .credit, .huabei: [.liability]
        case .debit, .wechatBalance, .alipayBalance: [.liquid]
        case .other, .unknown: [.liquid, .liability]
        }
    }

    var body: some View {
        Form {
            if !scan.warning.isEmpty {
                Section { Label(scan.warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            identity
            matching
            settlement
            if purpose == .advance && !scan.multipleSources { advances }
            coverage
            if let entry {
                Section {
                    Button("撤销这笔记账", role: .destructive) { askUndo = true }
                } footer: {
                    Text("只撤销 Puro 中的记录。已匹配的手记和已校准的余额不会重复恢复。")
                }
                .disabled(entry.isVoided)
            }
        }
        .tint(accent)
        .navigationTitle(entry == nil ? "核对这笔钱" : "补充或更正")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: preview) {
                Text("查看账户变化").frame(maxWidth: .infinity).frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(phase != .active)
            .padding()
            .background(.bar)
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if let entry { form.use(entry, postings: postings) }
            form.suggestCategory(from: entries)
            refreshSuggestion()
            checkDuplicates()
        }
        .onChange(of: scan.merchant) { _, _ in form.suggestCategory(from: entries) }
        .onChange(of: form.amount) { _, _ in
            separate = [:]
            if form.request.entryID == nil || (try? CaptureMoney.parse(form.amount)) != form.request.scan.amountCents {
                form.request.matches = [:]
                form.request.covered = []
            }
            checkDuplicates()
        }
        .onChange(of: scan.occurredAt) { _, _ in checkDuplicates(); refreshSuggestion() }
        .onChange(of: scan.purpose) { _, _ in checkDuplicates(); refreshSuggestion() }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { confirmation = nil; askUndo = false }
            if newPhase == .background { editor = nil }
        }
        .sheet(item: $editor) { target in
            AccountEditorView(category: target.category, account: nil,
                              newCreditCard: target.category == .liability && scan.funding == .credit)
                .privacySensitive()
                .overlay { if phase != .active { Color.appBackground.ignoresSafeArea() } }
        }
        .alert("请核对", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(errorMessage ?? "") }
        .confirmationDialog("撤销后保留更正记录，不能重复导入同一凭证。", isPresented: $askUndo, titleVisibility: .visible) {
            Button("确认撤销", role: .destructive) {
                guard let entry, phase == .active else { return }
                do {
                    try PaymentCapture.undo(entry.id, container: context.container)
                    onCommitted()
                } catch { errorMessage = error.localizedDescription }
            }
        }
        .navigationDestination(item: $confirmation) { plan in
            PaymentConfirmationView(plan: plan, onCommitted: onCommitted)
        }
    }

    private var identity: some View {
        Section {
            LabeledContent("金额（人民币）") {
                TextField("0.00", text: $form.amount).keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing).appNumber(.row)
                    .privateAmountField(form.amount, alignment: .trailing)
            }
            TextField("商户、对方或事由", text: $form.request.scan.merchant)
            Picker("用途", selection: Binding(get: { purpose }, set: { form.changePurpose($0) })) {
                ForEach(PaymentPurpose.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .disabled(scan.multipleSources)
            if purpose == .expense || purpose == .advance {
                Picker("消费分类", selection: $form.request.expenseCategory) {
                    Text("未分类").tag("")
                    ForEach(PaymentForm.expenseCategories, id: \.self) { Text($0).tag($0) }
                }
            }
            DatePicker("发生时间", selection: Binding(
                get: { scan.occurredAt ?? Date() }, set: { form.request.scan.occurredAt = $0 }
            ), in: ...Date(), displayedComponents: [.date, .hourAndMinute])
            Picker("支付渠道", selection: Binding(get: { scan.channel }, set: { channel in
                form.request.scan.channel = channel
                setFunding(.unknown)
                checkDuplicates()
            })) {
                ForEach(PaymentChannel.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            TextField("备注、门店或商品（选填）", text: $form.request.scan.note, axis: .vertical)
        } footer: {
            if let draft, draft.payment?.occurredAt == nil {
                Text("凭证未显示交易时间，已用识别时间预填。请核对实际时间。")
            }
        }
    }

    @ViewBuilder private var matching: some View {
        if entry == nil, let id = form.request.entryID, let old = entries.first(where: { $0.id == id }) {
            Section("补充到已有记录") {
                Text(old.summaryLabel(hidden: amountsHidden))
                Button("取消关联") {
                    form = PaymentForm(draft: draft, entry: nil)
                    checkDuplicates()
                    refreshSuggestion()
                }
            }
        } else if !candidateIDs.isEmpty && entry == nil {
            Section {
                ForEach(candidateIDs, id: \.self) { id in
                    if let old = entries.first(where: { $0.id == id && !$0.isVoided }) {
                        Button {
                            guard old.amountCents == (try? CaptureMoney.parse(form.amount)), old.purpose == purpose else {
                                errorMessage = "金额或用途和原单不同。请先核对凭证，或从记账记录更正原单。"
                                return
                            }
                            separate = [:]
                            form.use(old, postings: postings)
                            refreshSuggestion()
                        } label: {
                            Label(old.summaryLabel(hidden: amountsHidden), systemImage: "link")
                        }
                    }
                }
                Toggle("确认是另一笔交易", isOn: $form.request.distinct)
            } header: { Text("可能已记过，点原单进行补充") }
            footer: { Text("关联后保留原单的金额、账户和用途，请核对后再保存。") }
        }
    }

    @ViewBuilder private var settlement: some View {
        Section {
            if scan.multipleSources {
                Label("涉及多笔扣款，暂时只能记消费总额。请在各付款账户分别核对余额。", systemImage: "exclamationmark.triangle")
            } else {
                settlementFields
            }
        } header: { Text("资金归属") } footer: { if !scan.multipleSources { Text(settlementHelp) } }
    }

    @ViewBuilder private var settlementFields: some View {
        switch purpose {
        case .expense, .advance:
            Picker("实际付款方式", selection: Binding(get: { scan.funding }, set: { setFunding($0) })) {
                ForEach(FundingKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if scan.funding == .debit || scan.funding == .credit {
                TextField("银行（选填）", text: $form.request.scan.bank)
                    .onChange(of: scan.bank) { _, _ in invalidateSuggestion() }
                TextField("卡号末四位（选填）", text: $form.request.scan.lastFour)
                    .keyboardType(.numberPad)
                    .onChange(of: scan.lastFour) { _, _ in invalidateSuggestion() }
            }
            accountMenu("实际扣款", categories: paymentAccounts, id: $form.request.sourceID, funding: scan.funding)
            if let suggestion, let suggested = active.first(where: { $0.id == suggestion }),
               form.request.sourceID == nil, !form.request.outside {
                Button("使用上次匹配的「\(suggested.name)」") {
                    form.request.sourceID = suggestion
                    form.request.remember = false
                }
            }
            if let key = PaymentCapture.bindingKey(scan), form.request.sourceID != nil {
                if form.request.sourceID == suggestion {
                    Label("匹配已记住的 \(key)", systemImage: "link")
                        .appFont(.footnote).foregroundStyle(.secondary)
                } else {
                    Toggle("记住「\(key)」的对应账户", isOn: $form.request.remember)
                }
            }
            if purpose == .expense && form.request.sourceID == nil {
                Toggle("这个账户不在 Puro 管理", isOn: $form.request.outside)
            }
        case .refund:
            Picker("原消费", selection: $form.request.originalID) {
                Text("选择消费记录").tag(UUID?.none)
                ForEach(entries.filter { !$0.isVoided && $0.purpose == .expense }) { original in
                    Text(original.summaryLabel(hidden: amountsHidden)).tag(Optional(original.id))
                }
            }
            accountMenu("实际退到", categories: [.liquid, .liability], id: $form.request.destinationID)
        case .transfer, .repayment, .borrow, .collection:
            let from: AssetCategory = purpose == .borrow ? .liability : purpose == .collection ? .receivable : .liquid
            let to: AssetCategory = purpose == .repayment ? .liability : .liquid
            accountMenu(sourceTitle, categories: [from], id: $form.request.sourceID)
            accountMenu(purpose == .repayment ? "减少欠款" : "实际到账", categories: [to], id: $form.request.destinationID)
        }
        Menu {
            ForEach([AssetCategory.liquid, .liability, .receivable], id: \.self) { category in
                Button(category.title) { editor = AccountEditorTarget(category: category, account: nil) }
            }
        } label: { Label("新增资金、负债或应收条目", systemImage: "plus.circle") }
    }

    private var sourceTitle: String {
        switch purpose {
        case .collection: "冲抵应收"
        case .borrow: "新增到欠款"
        default: "实际转出"
        }
    }

    private var settlementHelp: String {
        switch purpose {
        case .expense where form.request.sourceID == nil:
            form.request.outside ? "只计入支出，不修改余额，不再提醒匹配。" : "只记消费，不改变余额。以后在「记账记录」里补上真实付款账户。"
        case .expense: "渠道和账户分别记录。使用银行卡付款时，钱包余额保持不变。"
        case .advance: "付款后可收回的部分记为应收，其余计入本人消费。新建应收时可先填零。"
        case .repayment: "只填写已实际归还的本金。利息及手续费需分开记为支出。"
        case .transfer: "只适用于本人账户之间已到账的等额转账。"
        case .refund: "收到实际退款后再确认。退回信用卡将减少待还金额。"
        case .borrow: "资金增加，待还本金一同增加。"
        case .collection: "收款后减少对应应收款，不计为收入。"
        }
    }

    private func accountMenu(_ title: String, categories: [AssetCategory], id: Binding<UUID?>, funding: FundingKind? = nil) -> some View {
        Picker(title, selection: Binding(get: { id.wrappedValue }, set: { value in
            if let previous = id.wrappedValue {
                separate[previous] = nil
                form.request.matches[previous] = nil
                form.request.covered.remove(previous)
            }
            id.wrappedValue = value
            form.request.outside = false
            form.request.remember = false
        })) {
            Text(purpose == .expense ? "只记消费" : "选择条目").tag(UUID?.none)
            ForEach(active.filter {
                categories.contains($0.category) && ($0.category != .liquid || $0.isSettlementCash) &&
                (funding?.accepts($0) ?? true)
            }) { account in
                Text("\(account.name) · \(account.category.title)").tag(Optional(account.id))
            }
        }
    }

    private var advances: some View {
        Section("可以收回的部分") {
            ForEach($form.parts) { $part in
                accountMenu("应收款", categories: [.receivable], id: $part.accountID)
                TextField("对方应还金额（元）", text: $part.text).keyboardType(.decimalPad)
                    .privateAmountField(part.text)
            }
            .onDelete { offsets in form.parts.remove(atOffsets: offsets) }
            Button("再拆一笔应收") { form.parts.append(AdvanceField()) }
        }
    }

    @ViewBuilder private var coverage: some View {
        let selected = active.filter { form.selectedIDs.contains($0.id) }
        if !selected.isEmpty {
            Section {
                ForEach(selected) { account in
                    let prior = postings.first { $0.entryID == form.request.entryID && $0.accountID == account.id && $0.reversedAt == nil }
                    let delta = intendedDelta(account)
                    if let prior, prior.deltaCents == delta {
                        LabeledContent(account.name, value: "复用原记录")
                    } else {
                        let possible = possibleMatches(account)
                        CoveragePicker(account: account, records: possible, request: $form.request,
                                       separate: $separate, calibration: calibration(account))
                    }
                }
            } header: { Text("逐个核对余额") }
            footer: { Text("新建账户填了付款后的余额，或已经手动更新过，选「余额已包含」就不会再扣。") }
        }
    }

    private func possibleMatches(_ account: AssetAccount) -> [BalanceRecord] {
        guard let delta = intendedDelta(account) else { return [] }
        let reversed = Set(records.compactMap(\.reversesRecordID))
        let used = Set(postings.filter { $0.reversedAt == nil }.compactMap(\.matchedRecordID))
        let when = scan.occurredAt ?? Date()
        return records.filter {
            $0.accountID == account.id && $0.captureEntryID == nil && $0.recordType != .adjustment &&
            $0.reversesRecordID == nil && !reversed.contains($0.id) &&
            !used.contains($0.id) && (try? PaymentAmount.cents($0.delta)) == delta &&
            abs($0.date.timeIntervalSince(when)) < 3 * 86_400
        }
    }

    private func calibration(_ account: AssetAccount) -> UUID? {
        guard let when = scan.occurredAt else { return nil }
        if let latest = records.first(where: {
            $0.accountID == account.id && $0.date > when && $0.captureEntryID == nil && $0.recordType == .balanceUpdate
        }) { return latest.id }
        return account.createdAt > when ? account.id : nil
    }

    private func checkCoverage() throws {
        for account in active where form.selectedIDs.contains(account.id) {
            if postings.contains(where: {
                $0.entryID == form.request.entryID && $0.accountID == account.id &&
                $0.reversedAt == nil && $0.deltaCents == intendedDelta(account)
            }) { continue }
            let id = account.id
            let matches = Set(possibleMatches(account).map(\.id))
            var evidence = matches
            if let check = calibration(account) { evidence.insert(check) }
            if form.request.covered.contains(id) { continue }
            if let old = form.request.matches[id] {
                guard matches.contains(old) else { throw PaymentValidationError("请重新选择与当前金额一致的流水") }
            } else if !evidence.isEmpty && separate[id] != evidence {
                throw PaymentValidationError("请先核对「\(account.name)」的余额是否已经包含这笔钱。")
            }
        }
    }

    private func intendedDelta(_ account: AssetAccount) -> Int64? {
        if let part = form.parts.first(where: { $0.accountID == account.id }) {
            return try? CaptureMoney.parse(part.text)
        }
        guard let amount = try? CaptureMoney.parse(form.amount) else { return nil }
        let source = form.request.sourceID == account.id
        return source == account.category.isLiability ? amount : -amount
    }

    private func setFunding(_ kind: FundingKind) {
        form.request.scan.funding = kind
        form.request.scan.bank = ""
        form.request.scan.lastFour = ""
        form.request.sourceID = nil
        form.request.remember = false
        form.request.outside = false
        refreshSuggestion()
    }

    private func invalidateSuggestion() {
        if form.request.sourceID == suggestion && form.request.entryID == nil { form.request.sourceID = nil }
        form.request.remember = false
        refreshSuggestion()
    }

    private func refreshSuggestion() {
        guard purpose == .expense || purpose == .advance else { suggestion = nil; return }
        suggestion = try? PaymentCapture.suggestedAccount(scan, container: context.container)
    }

    private func checkDuplicates() {
        form.request.distinct = false
        candidateIDs = []
        guard form.request.entryID == nil, let amount = try? CaptureMoney.parse(form.amount) else { return }
        var query = form.request
        query.scan.amountCents = amount
        candidateIDs = (try? PaymentCapture.candidates(query, container: context.container).map(\.id)) ?? []
    }

    private func preview() {
        do {
            try checkCoverage()
            var request = try form.validated()
            let changes = try PaymentCapture.preview(request, container: context.container)
            request.expectedChanges = changes
            var rows: [PaymentImpact] = []
            for account in active {
                guard let delta = changes[account.id] else { continue }
                let before = try PaymentAmount.cents(account.balance)
                request.expectedCents[account.id] = before
                rows.append(PaymentImpact(id: account.id, name: account.name, category: account.category,
                                          before: before, change: delta))
            }
            guard rows.count == changes.count else { throw PaymentValidationError("账户已变化，请重新进入核对") }
            confirmation = PaymentConfirmation(request: request, rows: rows)
        } catch { errorMessage = error.localizedDescription }
    }
}
