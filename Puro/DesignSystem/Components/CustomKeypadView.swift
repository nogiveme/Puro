import SwiftUI

/// 快捷弹窗内置的 3×4 等宽数字键盘。
struct CustomKeypadView: View {
    @Binding var text: String

    private let keys: [String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "delete"]

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
            spacing: 10
        ) {
            ForEach(keys, id: \.self) { key in
                Button {
                    handle(key)
                } label: {
                    Group {
                        if key == "delete" {
                            Image(systemName: "delete.left")
                        } else {
                            Text(key)
                        }
                    }
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.appPrimaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(
                        Color.appElevated,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func handle(_ key: String) {
        switch key {
        case "delete":
            guard !text.isEmpty else { return }
            text.removeLast()
        case ".":
            if text.isEmpty {
                text = "0."
            } else if !text.contains(".") {
                text += "."
            }
        default:
            if let dot = text.firstIndex(of: ".") {
                let decimals = text.distance(from: text.index(after: dot), to: text.endIndex)
                guard decimals < 2 else { return }
            }
            if text == "0" {
                text = key
            } else if text.count < 12 {
                text += key
            }
        }
    }
}
