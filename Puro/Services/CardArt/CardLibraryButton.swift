import SwiftUI

struct CardLibraryButton: View {
    var settingsRow = false
    var onChanged: () -> Void = {}
    @State private var showing = false
    @State private var shouldRetry = false

    var body: some View {
        Button {
            showing = true
        } label: {
            if settingsRow {
                SettingsRow(symbol: "creditcard", title: "卡面与存储") { SettingsDisclosure() }
            } else {
                Label("卡面与存储", systemImage: "square.stack.3d.up")
            }
        }
        .frame(minHeight: 44)
        .sheet(isPresented: $showing, onDismiss: {
            if shouldRetry {
                shouldRetry = false
                onChanged()
            }
        }) {
            NavigationStack { CardLibrarySettings(shouldRetry: $shouldRetry) }
        }
    }
}

private struct CardLibrarySettings: View {
    @Binding var shouldRetry: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @State private var details: CardArtStore.Details?
    @State private var operation: Operation?
    @State private var confirmClear = false
    @State private var checked = false
    @State private var failure: String?

    private enum Operation: Equatable {
        case wifi(Bool), refresh, clearCache

        var title: String {
            switch self {
            case .wifi: "正在更改网络设置…"
            case .refresh: "正在检查更新…"
            case .clearCache: "正在清除缓存…"
            }
        }
    }

    var body: some View {
        Form {
            if let operation { ProgressView(operation.title) }
            if let details {
                if details.configured {
                    preferences(details).disabled(operation != nil)
                    storage(details).disabled(operation != nil)
                } else {
                    Text("此版本暂时无法使用在线卡面，你仍可正常记账。")
                }
            } else if operation == nil {
                ProgressView("正在读取本机存储…")
            }
        }
        .scrollContentBackground(.hidden)
        .appScreenBackground()
        .tint(accent)
        .navigationTitle("卡面与存储")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if operation == .refresh {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { operation = nil }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }.disabled(operation != nil)
            }
        }
        .interactiveDismissDisabled(operation != nil)
        .task(id: operation) {
            if let operation {
                await perform(operation)
            } else {
                let info = await CardArtStore.shared.details()
                if !Task.isCancelled { details = info }
            }
        }
        .confirmationDialog("清除图片缓存？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除缓存", role: .destructive) { operation = .clearCache }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会保留账本、卡面目录和识别索引。重新下载前，离线时可能看不到部分卡面。")
        }
        .alert("操作未完成", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("知道了", role: .cancel) {} } message: { Text(failure ?? "") }
    }

    private func preferences(_ info: CardArtStore.Details) -> some View {
        Section {
            Toggle("仅通过 Wi-Fi 下载", isOn: Binding(
                get: { info.wifiOnly }, set: { operation = .wifi($0) }
            ))
        } header: {
            Text("此设备")
        } footer: {
            Text("目录和识别索引已随 App 安装，照片只在本机识别。更新卡库和查看新卡图时会联网，服务端可见所请求的卡图。搜索词和账户信息不会上传。")
        }
    }

    private func storage(_ info: CardArtStore.Details) -> some View {
        Section {
            LabeledContent("卡面目录", value: "\(info.count) 张")
            if let release = info.releaseID { LabeledContent("版本", value: release) }
            if let expiresAt = info.expiresAt {
                LabeledContent(expiresAt <= .now ? "目录已过期" : "目录有效至",
                               value: expiresAt.formatted(date: .abbreviated, time: .shortened))
            }
            Button("检查更新") { operation = .refresh }
            if checked { Text("目录已是最新版本").foregroundStyle(Color.appSecondaryText) }
            LabeledContent("卡库更新占用", value: bytes(info.indexBytes))
            LabeledContent("图片缓存", value: bytes(info.cacheBytes))
            if info.cacheBytes > 0 {
                Button("清除缓存", role: .destructive) { confirmClear = true }
            }
        } header: {
            Text("本机存储")
        } footer: {
            Text("卡面按需下载。清除图片缓存后，再次查看时会重新下载需要的图片。")
        }
    }

    private func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    private func perform(_ action: Operation) async {
        let store = CardArtStore.shared
        checked = false
        defer { if !Task.isCancelled { operation = nil } }
        do {
            switch action {
            case .wifi(let enabled): await store.setWiFiOnly(enabled)
            case .refresh: try await store.refresh()
            case .clearCache: try await store.clearCache()
            }
            try Task.checkCancellation()
            checked = action == .refresh
            if checked { shouldRetry = true }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}
