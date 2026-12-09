import SwiftUI

struct HotwordsView: View {
    @EnvironmentObject private var store: HotwordStore
    @EnvironmentObject private var modelManager: ModelManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var newPromptTerm = ""
    @State private var sourceText = ""
    @State private var targetText = ""
    @State private var isRegex = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        TextField("添加英文或专业术语（如 Kubernetes）", text: $newPromptTerm)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit(addPromptTerm)

                        Button("添加", action: addPromptTerm)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                newPromptTerm.trimmingCharacters(in: .whitespaces).isEmpty
                                    ? Color.secondary.opacity(0.25)
                                    : (colorScheme == .dark ? Color.white : Color(white: 0.11)),
                                in: Capsule()
                            )
                            .buttonStyle(.plain)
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
                    Text("解码器原生热词（\(store.promptHotwords.count)）")
                } footer: {
                    Text("直接注入 Qwen3-ASR / FunASR-Nano 解码器，建议保留最常用 25 个以内。")
                }

                Section {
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
                    .fontWeight(.medium)
                    .disabled(
                        sourceText.trimmingCharacters(in: .whitespaces).isEmpty
                            || targetText.trimmingCharacters(in: .whitespaces).isEmpty
                    )
                } header: {
                    Text("后处理替换规则")
                }

                Section {
                    ForEach(store.rules) { rule in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.source)
                                    .font(.subheadline.monospaced())
                                if rule.isRegex {
                                    Text("REGEX")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.14), in: Capsule())
                                }
                            }
                            Spacer()
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Text(rule.target)
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .onDelete { offsets in
                        store.rules.remove(atOffsets: offsets)
                    }
                } header: {
                    Text("已生效规则（\(store.rules.count)）")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("热词与纠错")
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
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func addPromptTerm() {
        let trimmed = newPromptTerm.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        store.addPromptHotword(trimmed)
        newPromptTerm = ""
    }
}
