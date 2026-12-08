import SwiftUI

struct HotwordsView: View {
    @EnvironmentObject private var store: HotwordStore
    @EnvironmentObject private var modelManager: ModelManager
    @Environment(\.dismiss) private var dismiss

    @State private var newPromptTerm = ""
    @State private var sourceText = ""
    @State private var targetText = ""
    @State private var isRegex = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("输入常说英文术语（如 Kubernetes、MRSet）", text: $newPromptTerm)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("添加") {
                            store.addPromptHotword(newPromptTerm)
                            newPromptTerm = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(newPromptTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    ForEach(Array(store.promptHotwords.enumerated()), id: \.offset) { _, term in
                        Text(term)
                            .font(.subheadline.monospaced())
                    }
                    .onDelete { offsets in
                        store.promptHotwords.remove(atOffsets: offsets)
                    }
                } header: {
                    Text("LLM 原生热词提示（\(store.promptHotwords.count) 个 · 强烈推荐）")
                } footer: {
                    Text("直接注入 Qwen3-ASR / FunASR-Nano 解码器，英文口音不标准也能精准拼写（建议保留最常用 25 个以内）。")
                }

                Section("后处理替换规则（兜底 · 保存即生效）") {
                    TextField("常见误识别（如 pie test）", text: $sourceText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("正确术语（如 pytest）", text: $targetText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("按正则表达式匹配", isOn: $isRegex)
                    Button("添加替换规则") {
                        store.addRule(source: sourceText, target: targetText, isRegex: isRegex)
                        sourceText = ""
                        targetText = ""
                        isRegex = false
                    }
                    .disabled(sourceText.trimmingCharacters(in: .whitespaces).isEmpty
                              || targetText.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                Section("当前替换规则（\(store.rules.count) 条 · 左滑删除）") {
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
