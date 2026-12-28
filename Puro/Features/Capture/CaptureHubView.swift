import SwiftUI
import SwiftData
import PhotosUI

struct CaptureButton: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var phase
    @State private var draftCount = 0
    @Query(filter: #Predicate<CaptureEntry> { $0.voidedAt == nil && $0.sourceID == nil && !$0.outside })
    private var unresolved: [CaptureEntry]

    var body: some View {
        let count = draftCount + unresolved.filter(\.pending).count
        Button { router.push(.capture) } label: {
            Image(systemName: "text.viewfinder")
                .appSymbol(.action)
                .foregroundStyle(Color.appPrimaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(count > 99 ? "99+" : String(count))
                            .appFont(.badge)
                            .foregroundStyle(Color.appCard)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 17, minHeight: 17)
                            .background(Color.appPrimaryText, in: Capsule())
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("智能识别，\(count) 笔待核对")
        .task(id: phase) {
            guard phase == .active else { return }
            draftCount = (try? await CaptureInbox.shared.drafts().count) ?? 0
        }
    }
}

private enum ReviewTarget: Hashable {
    case payment(UUID), portfolio([UUID]), manual
}

struct CaptureHubView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.appAccent) private var accent
    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKey.amountsHidden) private var hidden = false
    @AppStorage(CaptureInbox.enabledKey) private var acceptsShortcuts = false
    @Query(sort: \CaptureEntry.occurredAt, order: .reverse) private var history: [CaptureEntry]
    @State private var drafts: [CaptureDraft] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var importTask: Task<Void, Never>?
    @State private var progress = ""
    @State private var selection = Set<UUID>()
    @State private var review: ReviewTarget?
    @State private var message: String?
    @State private var showClear = false
    @State private var reveal = false

    var body: some View {
        Group {
            if ModelContainerFactory.sharedStoreUnavailable {
                ContentUnavailableView {
                    Label("共享账本暂时不可用", systemImage: "icloud.slash")
                } description: {
                    Text("为避免写入其他账本，识别记账已暂停。请解锁并重新打开 Puro，核对原账本后再试。")
                }
            } else if hidden && !reveal {
                ContentUnavailableView {
                    Label("金额已隐藏", systemImage: "eye.slash")
                } description: {
                    Text("核对截图需要查看金额、账户和交易详情。")
                } actions: {
                    Button("本次显示并核对") { reveal = true }.buttonStyle(.bordered)
                }
            } else {
                List {
                    actions
                    if !drafts.isEmpty { inbox }
                    historySection
                    Section {
                        NavigationLink {
                            CaptureSetupView()
                        } label: {
                            Label(acceptsShortcuts ? "轻点背面设置" : "设置双击背面记账", systemImage: "hand.tap")
                        }
                        NavigationLink {
                            CaptureBindingsView()
                        } label: {
                            Label("已记住的付款方式", systemImage: "link")
                        }
                    } footer: {
                        Text("只识别主动提供的截图。原图不会随草稿保存，确认前不会更新账本。")
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.appBackground)
                .refreshable { await reload() }
                .task(id: phase) {
                    if phase == .active { await reload() }
                }
            }
        }
        .navigationTitle("智能识别")
        .navigationBarTitleDisplayMode(.inline)
        .tint(accent)
        .navigationDestination(item: $review) { target in
            switch target {
            case .manual:
                PaymentReviewView { finish([]) }
            case .payment(let id):
                if let draft = drafts.first(where: { $0.id == id }) {
                    PaymentReviewView(draft: draft) { finish([id]) }
                } else {
                    ContentUnavailableView("草稿已过期或被清除", systemImage: "clock")
                }
            case .portfolio(let ids):
                let group = drafts.filter { ids.contains($0.id) }
                if group.count == ids.count {
                    HoldingsReviewView(drafts: group) { finish(ids) }
                } else {
                    ContentUnavailableView("部分草稿已失效，请重新选择", systemImage: "clock")
                }
            }
        }
        .alert("智能识别", isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) { Button("知道了", role: .cancel) {} } message: { Text(message ?? "") }
        .confirmationDialog("清空所有未确认的截图草稿？已入账的记录会保留。", isPresented: $showClear, titleVisibility: .visible) {
            Button("清空草稿", role: .destructive) {
                Task {
                    do { try await CaptureInbox.shared.removeAll(); await reload() }
                    catch { message = "清理失败，请重试。" }
                }
            }
        }
        .onDisappear { importTask?.cancel() }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            importTask = Task { await ingest(items) }
        }
        .onChange(of: phase) { _, next in
            if next == .background {
                importTask?.cancel()
                if hidden { review = nil; reveal = false }
            }
        }
    }

    private var actions: some View {
        Section {
            PhotosPicker(selection: $photos, maxSelectionCount: 12, selectionBehavior: .ordered, matching: .images) {
                Label("选取付款或持仓截图", systemImage: "photo.on.rectangle.angled")
                    .frame(minHeight: 36)
            }
            .appFont(.listTitle)
            .disabled(!progress.isEmpty)
            if !progress.isEmpty {
                HStack {
                    ProgressView()
                    Text(progress).appFont(.subheadline)
                    Spacer()
                    Button("停止") { importTask?.cancel() }
                }
            }
            Button { review = .manual } label: { Label("手动记一笔", systemImage: "square.and.pencil") }
        } footer: {
            Text("可一次选多张。同一券商账户的多屏持仓可以合并核对。")
        }
    }

    private var inbox: some View {
        Section {
            ForEach(drafts) { draft in
                Button {
                    if draft.portfolio != nil {
                        if !selection.insert(draft.id).inserted { selection.remove(draft.id) }
                    } else { review = .payment(draft.id) }
                } label: {
                    CaptureDraftRow(draft: draft, selected: selection.contains(draft.id))
                        .environment(\.reviewingAmounts, reveal && phase == .active)
                }
                .swipeActions {
                    Button("删除", role: .destructive) { Task { await discard([draft.id]) } }
                }
            }
            if !selection.isEmpty {
                Button("核对选中的 \(selection.count) 张持仓截图") {
                    review = .portfolio(drafts.map(\.id).filter { selection.contains($0) })
                }
            }
        } header: {
            HStack {
                Text("待核对 · \(drafts.count)")
                Spacer()
                Button("清空") { showClear = true }
            }
        } footer: {
            Text("未确认草稿仅在本机保留 24 小时。可先选择「只记消费」，以后再补付款账户。")
        }
    }

    private var historySection: some View {
        let pending = history.filter(\.pending).count
        return Section("账本") {
            NavigationLink {
                CaptureHistoryView()
            } label: {
                HStack {
                    Label("记账记录", systemImage: "list.bullet.rectangle")
                    Spacer()
                    if pending > 0 { Text("\(pending) 笔待匹配").appFont(.caption).foregroundStyle(.secondary) }
                }
            }
            NavigationLink {
                HoldingsHistoryView()
            } label: {
                Label("持仓导入记录", systemImage: "chart.xyaxis.line")
            }
        }
    }

    private func reload() async {
        do {
            let updated = try await CaptureInbox.shared.drafts()
            // A process can exit between the SwiftData save and the file removal.
            var completed = Set<UUID>()
            if let first = updated.map(\.createdAt).min() {
                let book = ModelContext(context.container)
                let posted = try book.fetch(FetchDescriptor<CaptureSubmission>(predicate: #Predicate {
                    $0.committedAt >= first
                }))
                completed.formUnion(posted.map(\.id))
                let batches = try book.fetch(FetchDescriptor<HoldingsBatch>(predicate: #Predicate {
                    $0.createdAt >= first
                }))
                for batch in batches {
                    if let plan = try? batch.decoded() { completed.formUnion(plan.ids) }
                }
            }
            drafts = updated.filter { !completed.contains($0.id) }
            selection.formIntersection(drafts.map(\.id))
            for draft in updated where completed.contains(draft.id) {
                try await CaptureInbox.shared.remove(draft.id)
            }
        } catch { message = "无法读取本机草稿，请解锁设备后重试。" }
    }

    private func finish(_ ids: [UUID]) {
        review = nil
        Task { await discard(ids) }
    }

    private func discard(_ ids: [UUID]) async {
        do {
            for id in ids { try await CaptureInbox.shared.remove(id) }
        } catch { message = "未能移除草稿，请刷新后重试。请勿重复入账。" }
        await reload()
    }

    private func ingest(_ items: [PhotosPickerItem]) async {
        defer { progress = ""; importTask = nil }
        var saved: [CaptureDraft] = []
        var issues: [String] = []
        for (offset, item) in items.enumerated() {
            guard !Task.isCancelled else { break }
            progress = "本机识别 \(offset + 1) / \(items.count)"
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw CaptureError.invalidImage }
                let draft = try await CaptureReader.read(data)
                try await CaptureInbox.shared.save(draft)
                saved.append(draft)
            } catch is CancellationError { break }
            catch {
                let reason = (error as? CaptureError)?.errorDescription ?? "无法读取图片，请更换截图。"
                issues.append("第 \(offset + 1) 张 · \(reason)")
            }
        }
        await reload()
        guard !Task.isCancelled else { return }
        selection = Set(saved.filter { $0.portfolio != nil }.map(\.id))
        if !issues.isEmpty { message = issues.joined(separator: "\n") }
        else if saved.count == 1, let only = saved.first, review == nil {
            review = only.portfolio == nil ? .payment(only.id) : .portfolio([only.id])
        }
    }
}

private struct CaptureDraftRow: View {
    let draft: CaptureDraft
    let selected: Bool

    var body: some View {
        HStack {
            if let scan = draft.portfolio {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                Text("持仓 · \(scan.holdings.count) 行")
            } else if let payment = draft.payment {
                Image(systemName: "receipt")
                Text(payment.merchant.isEmpty ? payment.purpose.label : payment.merchant)
                    .lineLimit(1)
                Text(CaptureMoney.format(payment.amountCents)).appNumber(.row).privateAmount(width: 62)
            }
            Spacer()
            Text(draft.createdAt, format: .dateTime.hour().minute()).appFont(.caption).foregroundStyle(.secondary)
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct CaptureSetupView: View {
    @AppStorage(CaptureInbox.enabledKey) private var enabled = false

    var body: some View {
        Form {
            Section {
                Toggle("允许快捷指令暂存草稿", isOn: $enabled)
            } footer: {
                Text("解锁设备后可保存识别出的金额、商户、卡尾号或持仓等必要字段。不会读取账本或自动入账。草稿本机保存 24 小时，可提前清空。")
            }
            Section("创建快捷指令") {
                Text("1. 在「快捷指令」中点 ＋，添加「截屏」操作。")
                Text("2. 搜索 Puro 并添加「识别记账截图」。把上一步的截屏作为输入，命名为「Puro 记账」。")
                Text("3. 在系统设置中打开「辅助功能 → 触控 → 轻点背面 → 轻点两下」，选择「Puro 记账」。")
            }
            Section("试一笔") {
                Text("想在识别后直接打开 Puro，可在指令最后加上「打开 App」，选择 Puro。")
                Text("在付款详情或持仓页轻点手机背面两下。打开 Puro 首页，点取景框核对。若金额被隐藏或页面禁止截屏，可手动录入。")
            }
        }
        .navigationTitle("轻点背面")
    }
}
