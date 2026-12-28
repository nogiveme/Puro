import SwiftUI
import SwiftData

struct CSVReviewView: View {
    let preview: CSVImportPreview
    let didImport: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.amountsHidden) private var amountsHidden = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("新增 \(preview.accounts.count) 条明细及 \(preview.additions.count) 个定义")
                    if let error { Text(error).foregroundStyle(Color.appNegative) }
                } footer: {
                    Text("金额按人民币录入。现有条目不会被覆盖。")
                }
                if !preview.issues.isEmpty {
                    Section("请修正后重新导入") {
                        ForEach(preview.issues.indices, id: \.self) { index in
                            Text(preview.issues[index]).foregroundStyle(Color.appNegative)
                        }
                    }
                }
                if !preview.skipped.isEmpty {
                    Section("跳过重复的条目") {
                        ForEach(preview.skipped.indices, id: \.self) { index in
                            Text(preview.skipped[index])
                        }
                    }
                }
                if !preview.additions.isEmpty {
                    Section("新增定义") {
                        ForEach(preview.additions, id: \.id) { definition in
                            LabeledContent(definition.name, value: definitionLabel(definition.kind))
                        }
                    }
                }
                if !preview.accounts.isEmpty {
                    Section("明细与归属") {
                        ForEach(preview.accounts.indices, id: \.self) { index in
                            let row = preview.accounts[index]
                            let category = row.customCategoryName.isEmpty ? row.category.title : row.customCategoryName
                            VStack(alignment: .leading) {
                                LabeledContent(row.name, value: amountsHidden ? "••••" : MoneyFormat.currency(row.balance))
                                Text([category, row.investmentAccountName, row.groupName, row.isArchived ? "已归档" : ""]
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .appFont(.footnote).foregroundStyle(Color.appSecondaryText)
                            }
                            .privacySensitive()
                        }
                    }
                }
            }
            .navigationTitle("预览 CSV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认导入") { commit() }.disabled(!preview.canSave)
                }
            }
        }
    }

    private func definitionLabel(_ kind: CSVDefinition.Kind) -> String {
        switch kind {
        case .category: "资产类型"
        case .broker: "投资账户"
        case .fixedKind: "实物类型"
        case .group: "分组"
        }
    }

    private func commit() {
        do {
            let count = try CSVService.importAccounts(from: preview.text, context: context, expected: preview)
            dismiss()
            didImport("已导入 \(count) 条明细及 \(preview.additions.count) 个定义")
        } catch {
            self.error = error.localizedDescription
        }
    }
}
