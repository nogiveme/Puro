import SwiftUI
import SwiftData

struct CoveragePicker: View {
    let account: AssetAccount
    let records: [BalanceRecord]
    @Binding var request: PaymentRequest
    @Binding var separate: [UUID: Set<UUID>]

    let calibration: UUID?

    private enum Mode: Hashable {
        case undecided, post, covered, existing(UUID)
    }

    private var selection: Binding<Mode> {
        let id = account.id
        let candidates = Set(records.map(\.id) + [calibration].compactMap { $0 })
        return Binding(get: {
            if let match = request.matches[id], candidates.contains(match) { return .existing(match) }
            if request.covered.contains(id) { return .covered }
            if !candidates.isEmpty && separate[id] != candidates { return .undecided }
            return .post
        }, set: { mode in
            request.covered.remove(id)
            request.matches.removeValue(forKey: id)
            separate.removeValue(forKey: id)
            switch mode {
            case .undecided: break
            case .covered: request.covered.insert(id)
            case .post: separate[id] = candidates
            case .existing(let match): request.matches[id] = match
            }
        })
    }

    var body: some View {
        Picker(account.name, selection: selection) {
            if !records.isEmpty || calibration != nil {
                Text(records.isEmpty ? "已校准，请选择" : "有同额流水，请选择").tag(Mode.undecided)
            }
            Text(records.isEmpty ? "本次更新" : "另一笔，本次更新").tag(Mode.post)
            Text("余额已包含").tag(Mode.covered)
            ForEach(records) { record in
                let time = record.date.formatted(.dateTime.month().day().hour().minute())
                let detail = record.note.isEmpty ? record.recordType.title : record.note
                Text("关联 \(time) · \(detail)").tag(Mode.existing(record.id))
            }
        }
    }
}

struct PaymentImpact: Identifiable {
    let id: UUID
    let name: String
    let category: AssetCategory
    let before: Int64
    let change: Int64
}

struct PaymentConfirmation: Hashable {
    let id = UUID()
    let request: PaymentRequest
    let rows: [PaymentImpact]

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var netChange: Int64 {
        rows.reduce(0) { $0 + ($1.category.isLiability ? -$1.change : $1.change) }
    }

    var expense: Int64 {
        switch request.scan.purpose {
        case .expense: request.scan.amountCents
        case .advance: request.scan.amountCents - request.advances.values.reduce(0, +)
        case .refund: -request.scan.amountCents
        default: 0
        }
    }
}

struct PaymentConfirmationView: View {
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @State private var revealForReview = false
    let plan: PaymentConfirmation
    let onCommitted: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Environment(\.appAccent) private var accent
    @State private var submitting = false
    @State private var errorMessage: String?

    private var scan: PaymentScan { plan.request.scan }
    private var pending: Bool { scan.purpose == .expense && plan.request.sourceID == nil }

    var body: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    Text(scan.merchant.isEmpty ? scan.purpose.label : scan.merchant).appFont(.listTitle)
                    AmountLabel(text: CaptureMoney.format(scan.amountCents), style: .hero)
                    Text("\(scan.channel.label) · \(scan.purpose.label)").foregroundStyle(.secondary)
                    if !scan.note.isEmpty { Text(scan.note).appFont(.footnote).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            Section {
                if plan.rows.isEmpty {
                    Label("账户余额不变", systemImage: "equal.circle")
                }
                ForEach(plan.rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(row.name).appFont(.listTitle)
                            Spacer()
                            Text(row.change == 0 ? "不变" : CaptureMoney.format(row.change, signed: true)).privateAmount()
                        }
                        let before = CaptureMoney.format(row.before)
                        let after = CaptureMoney.format(row.before + row.change)
                        HStack(spacing: 4) {
                            Text(row.category.title)
                            Text(before).privateAmount(width: 64)
                            Text("→")
                            Text(after).privateAmount(width: 64)
                        }
                        .appFont(.subheadline).foregroundStyle(.secondary)
                        if plan.request.matches[row.id] != nil {
                            Text("已关联原流水").appFont(.caption)
                        } else if plan.request.covered.contains(row.id) {
                            Text("余额已包含").appFont(.caption)
                        }
                    }
                    .monospacedDigit()
                }
            } header: { Text("本次账户变化") } footer: {
                if scan.multipleSources {
                    Text("组合付款只统计消费总额。请单独校准各账户余额。")
                } else if pending {
                    Text(plan.request.outside ? "由账外账户支付，只统计支出。" : "暂不指定扣款账户。之后可在记账记录里补充账户。")
                } else if scan.purpose == .repayment || scan.purpose == .collection {
                    Text("只冲抵本金，不计入收支。")
                } else if scan.purpose == .refund {
                    Text("请确认退款已实际到账，或已抵扣待还金额。")
                }
            }
            Section {
                LabeledContent(plan.expense < 0 ? "冲减消费" : "本人消费") {
                    Text(CaptureMoney.format(abs(plan.expense))).privateAmount()
                }
                if !plan.request.expenseCategory.isEmpty && plan.expense > 0 {
                    LabeledContent("消费分类", value: plan.request.expenseCategory)
                }
                LabeledContent("净资产变化") {
                    Text(CaptureMoney.format(plan.netChange, signed: true)).privateAmount()
                }
            } footer: {
                if plan.request.entryID != nil {
                    Text("保存后替换原单。本人消费显示更正后的金额，净资产只显示本次变化。")
                }
            }
            .monospacedDigit()
        }
        .environment(\.reviewingAmounts, revealForReview && phase == .active)
        .onChange(of: phase) { _, value in
            if value != .active { revealForReview = false }
        }
        .toolbar {
            if amountsHidden {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { revealForReview.toggle() } label: {
                        Image(systemName: revealForReview ? "eye" : "eye.slash")
                    }
                    .accessibilityLabel(revealForReview ? "隐藏金额" : "本次显示金额")
                }
            }
        }
        .navigationTitle("确认记账")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: commit) {
                Text(plan.request.entryID != nil ? "确认更新" : pending ? "只记消费" : "确认入账")
                    .frame(maxWidth: .infinity).frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(submitting || phase != .active)
            .padding().background(.bar)
        }
        .alert("未能入账", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(errorMessage ?? "") }
    }

    private func commit() {
        guard !submitting, phase == .active else { return }
        submitting = true
        do {
            try PaymentCapture.commit(plan.request, container: context.container)
            onCommitted()
        } catch {
            errorMessage = error.localizedDescription
            submitting = false
        }
    }
}
