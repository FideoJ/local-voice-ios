import SwiftUI

struct HotwordsView: View {
    @EnvironmentObject private var store: HotwordStore
    @Environment(\.dismiss) private var dismiss

    @State private var sourceText = ""
    @State private var targetText = ""
    @State private var isRegex = false

    var body: some View {
        NavigationStack {
            List {
                Section("添加替换规则（保存即生效）") {
                    TextField("常见误识别（如 pie test）", text: $sourceText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("正确术语（如 pytest）", text: $targetText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("按正则表达式匹配", isOn: $isRegex)
                    Button("添加规则") {
                        store.add(source: sourceText, target: targetText, isRegex: isRegex)
                        sourceText = ""
                        targetText = ""
                        isRegex = false
                    }
                    .disabled(sourceText.trimmingCharacters(in: .whitespaces).isEmpty
                              || targetText.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                Section("当前规则（\(store.rules.count) 条 · 左滑删除）") {
                    ForEach(store.rules) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.source)
                                    .font(.subheadline.monospaced())
                                if rule.isRegex {
                                    Text("REGEX")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            Image(systemName: "arrow.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(rule.target)
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .onDelete { offsets in
                        store.rules.remove(atOffsets: offsets)
                    }
                }
            }
            .navigationTitle("热词 / 术语纠错")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("恢复默认") {
                        store.resetDefaults()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }
}
