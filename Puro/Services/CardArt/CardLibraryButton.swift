import SwiftUI

/// Available before the first download, including when a device restores a ledger.
struct CardLibraryButton: View {
    var settingsRow = false
    var onChanged: () -> Void = {}
    var onPresentationChange: (Bool) -> Void = { _ in }
    @State private var showing = false
    @State private var shouldRetry = false

    var body: some View {
        Button {
            onPresentationChange(true)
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
            onPresentationChange(false)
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
        case online(Bool), wifi(Bool), refresh, clearCache

        var title: String {
            switch self {
            case .online(true): "正在下载卡面目录…"
            case .online(false): "正在停用在线卡面…"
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
                    if details.online || details.indexBytes > 0 || details.cacheBytes > 0 {
                        storage(details).disabled(operation != nil)
                    }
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
            if operation == .online(true) || operation == .refresh {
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
            Button(info.online ? "停用在线卡面" : "使用在线卡面") {
                operation = .online(!info.online)
            }
        } header: {
            Text("此设备")
        } footer: {
            Text("照片只在本机识别。启用后会联网下载目录和标准卡面，服务端可见请求的卡图。首次识别还会下载索引。搜索词和账户信息不会上传。")
        }
    }

    private func storage(_ info: CardArtStore.Details) -> some View {
        Section {
            LabeledContent("卡面目录", value: "\(info.onlineCount) 张")
            if let release = info.releaseID { LabeledContent("版本", value: release) }
            if let expiresAt = info.expiresAt {
                LabeledContent(expiresAt <= .now ? "目录已过期" : "目录有效至",
                               value: expiresAt.formatted(date: .abbreviated, time: .shortened))
            }
            if info.online {
                Button("检查更新") { operation = .refresh }
                if checked { Text("目录已是最新版本").foregroundStyle(Color.appSecondaryText) }
            }
            LabeledContent("目录与识别索引", value: bytes(info.indexBytes))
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
            case .online(let enabled): try await store.setOnline(enabled)
            case .wifi(let enabled): await store.setWiFiOnly(enabled)
            case .refresh: try await store.refresh()
            case .clearCache: try await store.clearCache()
            }
            try Task.checkCancellation()
            checked = action == .refresh
            switch action {
            case .online(let enabled): shouldRetry = enabled
            case .refresh: shouldRetry = true
            default: break
            }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}
