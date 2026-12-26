import SwiftUI
import UniformTypeIdentifiers

struct CardPackImportButton: View {
    var onImported: () -> Void = {}
    @State private var picking = false
    @State private var restoring = false
    @State private var installing = false
    @State private var failure: String?
    @State private var details: CardArtStore.Details?

    var body: some View {
        Group {
            if installing {
                HStack { ProgressView(); Text("正在校验卡库…") }
            } else if let details {
                Menu {
                    Text("本机卡面 \(details.count) 张")
                    Button("导入新卡库", systemImage: "square.and.arrow.down") { picking = true }
                    if details.canRevert {
                        Button("恢复上一版", systemImage: "arrow.uturn.backward") { restoring = true }
                    }
                } label: {
                    Label("管理卡库", systemImage: "square.stack.3d.up")
                }
            } else {
                Button("导入离线卡库", systemImage: "square.and.arrow.down") { picking = true }
            }
        }
        .frame(minHeight: 44)
        .task { details = await CardArtStore.shared.details() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            switch result {
            case let .success(url):
                guard url.pathExtension.lowercased() == "purocards" else {
                    failure = "请选择后缀为 .purocards 的卡库文件"
                    return
                }
                update(from: url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { failure = "无法打开文件，请重新选择" }
            }
        }
        .confirmationDialog("恢复上一版离线卡库？", isPresented: $restoring, titleVisibility: .visible) {
            Button("恢复上一版") { update(from: nil) }
        } message: {
            Text("不会修改账本。上一版未收录的卡面会暂时隐藏。")
        }
        .alert("未更换卡库", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func update(from url: URL?) {
        installing = true
        Task {
            defer { installing = false }
            do {
                if let url { try await CardArtStore.shared.install(from: url) }
                else { try await CardArtStore.shared.revert() }
                details = await CardArtStore.shared.details()
                NotificationCenter.default.post(name: .cardPackChanged, object: nil)
                onImported()
            } catch {
                failure = (error as? CardArtFailure)?.errorDescription ?? "请检查卡库文件和本机可用空间后重试"
            }
        }
    }
}
