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
                .presentationDetents([.height(300), .large])
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(Color.appBackground)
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
    @State private var failure: String?

    private enum Operation: Equatable {
        case wifi(Bool), clearCache

        var title: String {
            switch self {
            case .wifi: "正在更改网络设置…"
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
        .confirmationDialog("清除卡面缓存？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除缓存", role: .destructive) { operation = .clearCache }
            Button("取消", role: .cancel) {}
        } message: {
            Text("账本数据不受影响。重新下载前，离线时可能看不到部分卡面。")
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
        }
    }

    private func storage(_ info: CardArtStore.Details) -> some View {
        Section {
            LabeledContent("卡面缓存", value: bytes(info.cacheBytes))
            if info.cacheBytes > 0 {
                Button("清除缓存", role: .destructive) { confirmClear = true }
            }
        } footer: {
            Text("清除后，再次查看卡面时会重新下载。账本数据不受影响。")
        }
    }

    private func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    private func perform(_ action: Operation) async {
        let store = CardArtStore.shared
        defer { if !Task.isCancelled { operation = nil } }
        do {
            switch action {
            case .wifi(let enabled):
                await store.setWiFiOnly(enabled)
                shouldRetry = true
            case .clearCache: try await store.clearCache()
            }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}
