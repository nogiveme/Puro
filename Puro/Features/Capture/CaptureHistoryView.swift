import SwiftUI
import SwiftData

extension CaptureEntry {
    func summaryLabel(hidden: Bool) -> String {
        let time = occurredAt.formatted(.dateTime.month().day().hour().minute())
        let title = merchant.isEmpty ? purpose.label : merchant
        if hidden { return "\(time) · \(title)" }
        return "\(time) · \(title) · \(CaptureMoney.format(amountCents))"
    }
}

struct CaptureHistoryView: View {
    @Query(sort: \CaptureEntry.occurredAt, order: .reverse) private var entries: [CaptureEntry]
    @Query private var postings: [CapturePosting]
    @State private var pendingOnly = false
    @State private var search = ""
    @State private var editing: UUID?

    private var filtered: [CaptureEntry] {
        entries.filter { entry in
            guard !pendingOnly || entry.pending else { return false }
            return search.isEmpty || [entry.merchant, entry.note, entry.channel.label, entry.expenseCategoryRaw,
                                      entry.purpose.label, entry.bank, entry.lastFour].contains {
                $0.localizedStandardContains(search)
            }
        }
    }

    var body: some View {
        List {
            Toggle("只看待匹配账户", isOn: $pendingOnly)
            if filtered.isEmpty {
                ContentUnavailableView("没有符合条件的记录", systemImage: "list.bullet.rectangle")
            }
            ForEach(filtered) { entry in
                Button { editing = entry.id } label: {
                    row(entry)
                }
                .buttonStyle(.plain)
                .disabled(entry.isVoided)
            }
        }
        .navigationTitle("记账记录")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "商户、门店、商品或分类")
        .navigationDestination(item: $editing) { id in
            if let entry = entries.first(where: { $0.id == id }) {
                PaymentReviewView(entry: entry) { editing = nil }
            }
        }
    }

    private func row(_ entry: CaptureEntry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: entry.purpose.symbol)
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 5) {
                ValueRow(
                    label: Text(entry.merchant.isEmpty ? entry.purpose.label : entry.merchant)
                        .appFont(.listTitle),
                    value: AmountLabel(text: CaptureMoney.format(entry.amountCents), style: .row)
                        .strikethrough(entry.isVoided)
                )
                HStack {
                    Text(entry.occurredAt, format: .dateTime.year().month().day().hour().minute())
                    Text(entry.channel.label)
                    if !entry.expenseCategoryRaw.isEmpty { Text(entry.expenseCategoryRaw) }
                }
                .appFont(.caption).foregroundStyle(.secondary)
                if !entry.note.isEmpty { Text(entry.note).appFont(.footnote).lineLimit(2) }
                if entry.isVoided {
                    Text("已撤销").appFont(.footnote)
                } else if entry.pending || entry.multipleSources {
                    Text(entry.multipleSources ? "组合付款 · 只记消费" : "只记消费 · 待匹配账户")
                        .appFont(.footnote).foregroundStyle(.orange)
                } else {
                    Text(entry.purpose.label).appFont(.footnote).foregroundStyle(.secondary)
                    if entry.outside {
                        Text("账外账户 · 只记消费").appFont(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(postings.filter { $0.entryID == entry.id && $0.reversedAt == nil }) { posting in
                            let suffix = posting.matchedRecordID != nil ? "（原流水）" : posting.appliedCents == 0 ? "（已包含）" : ""
                            HStack {
                                Text(posting.accountName + suffix)
                                Text(CaptureMoney.format(posting.deltaCents, signed: true)).privateAmount(width: 64)
                            }
                            .appFont(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if entry.purpose == .advance && !entry.isVoided {
                    VStack(alignment: .leading) {
                        LabeledContent("本人消费") { Text(CaptureMoney.format(entry.expenseCents)).privateAmount() }
                        LabeledContent("应收") { Text(CaptureMoney.format(entry.amountCents - entry.expenseCents)).privateAmount() }
                    }
                    .appNumber(.secondary)
                }
            }
        }
        .opacity(entry.isVoided ? 0.6 : 1)
        .contentShape(Rectangle())
    }
}

struct CaptureBindingsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \CaptureBinding.createdAt, order: .reverse) private var bindings: [CaptureBinding]
    @Query private var accounts: [AssetAccount]
    @State private var failed = false

    var body: some View {
        let current = bindings.filter { $0.endedAt == nil }
        List {
            if current.isEmpty {
                ContentUnavailableView("还没有记住的付款方式", systemImage: "link")
            }
            Section {
                ForEach(current) { binding in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(binding.key).appFont(.listTitle)
                        let account = accounts.first { $0.id == binding.accountID && !$0.isArchived }
                        Text(account?.name ?? "账户不可用").foregroundStyle(.secondary)
                        Button("解除关联", role: .destructive) {
                            do { try PaymentCapture.unbind(binding.id, container: context.container) }
                            catch { failed = true }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } footer: {
                Text("只在付款方式吻合时提供建议。解除关联不会修改历史账目。")
            }
        }
        .navigationTitle("已记住的付款方式")
        .navigationBarTitleDisplayMode(.inline)
        .alert("解除关联失败，请重试", isPresented: $failed) { Button("好", role: .cancel) {} }
    }
}
