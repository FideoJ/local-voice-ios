import Foundation

struct HotwordRule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var source: String
    var target: String
    var isRegex: Bool = false
}

@MainActor
final class HotwordStore: ObservableObject {
    /// Native LLM decoder hotwords (directly injected into Qwen3-ASR / FunASR-Nano prompt).
    @Published var promptHotwords: [String] = [] {
        didSet { savePromptHotwords() }
    }

    /// Post-processing exact/regex cleanup rules (works for all models).
    @Published var rules: [HotwordRule] = [] {
        didSet { saveRules() }
    }

    private let promptStorageKey = "local_voice_prompt_hotwords_v1"
    private let rulesStorageKey = "local_voice_hotword_rules_v1"

    static let defaultPromptHotwords: [String] = [
        "T3 Code",
        "Claude Code",
        "GitLab",
        "GitHub",
        "pytest",
        "Python",
        "Docker",
        "Kubernetes",
        "Grafana",
        "SwiftUI",
        "Xcode",
        "SideStore",
        "sherpa-onnx",
        "Qwen3-ASR",
        "SenseVoice",
        "API",
        "CI/CD",
    ]

    static let defaultRules: [HotwordRule] = [
        HotwordRule(source: "t3 code", target: "T3 Code"),
        HotwordRule(source: "t 3 code", target: "T3 Code"),
        HotwordRule(source: "t3code", target: "T3 Code"),
        HotwordRule(source: "claude code", target: "Claude Code"),
        HotwordRule(source: "git lab", target: "GitLab"),
        HotwordRule(source: "git hub", target: "GitHub"),
        HotwordRule(source: "pie test", target: "pytest"),
        HotwordRule(source: "pi test", target: "pytest"),
        HotwordRule(source: "派森", target: "Python"),
        HotwordRule(source: "docker", target: "Docker"),
        HotwordRule(source: "kubernetes", target: "Kubernetes"),
        HotwordRule(source: "k8s", target: "K8s"),
        HotwordRule(source: "sense voice", target: "SenseVoice"),
        HotwordRule(source: "sherpa onnx", target: "sherpa-onnx"),
        HotwordRule(source: "swift ui", target: "SwiftUI"),
        HotwordRule(source: "x code", target: "Xcode"),
        HotwordRule(source: "gra fana", target: "Grafana"),
        HotwordRule(source: "\\bP\\s*R\\b", target: "PR", isRegex: true),
        HotwordRule(source: "\\bM\\s*R\\b", target: "MR", isRegex: true),
        HotwordRule(source: "\\bC\\s*I\\b", target: "CI", isRegex: true),
        HotwordRule(source: "\\bA\\s*P\\s*I\\b", target: "API", isRegex: true),
    ]

    init() {
        load()
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: promptStorageKey),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            promptHotwords = decoded
        } else {
            promptHotwords = Self.defaultPromptHotwords
        }

        if let data = UserDefaults.standard.data(forKey: rulesStorageKey),
           let decoded = try? JSONDecoder().decode([HotwordRule].self, from: data) {
            rules = decoded
        } else {
            rules = Self.defaultRules
        }
    }

    private func savePromptHotwords() {
        if let data = try? JSONEncoder().encode(promptHotwords) {
            UserDefaults.standard.set(data, forKey: promptStorageKey)
        }
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: rulesStorageKey)
        }
    }

    func resetDefaults() {
        promptHotwords = Self.defaultPromptHotwords
        rules = Self.defaultRules
    }

    func addPromptHotword(_ term: String) {
        let cleaned = term
            .replacingOccurrences(of: ",", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if !promptHotwords.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            promptHotwords.insert(cleaned, at: 0)
        }
    }

    func addRule(source: String, target: String, isRegex: Bool = false) {
        let s = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !t.isEmpty else { return }
        rules.insert(HotwordRule(source: s, target: t, isRegex: isRegex), at: 0)
    }

    /// Comma-separated hotwords for Qwen3-ASR / FunASR-Nano native prompt biasing.
    /// Keep concise so prompt tokens do not crowd out audio KV cache (max_total_len=512).
    var llmHotwordsCSV: String {
        var result: [String] = []
        var charBudget = 0
        for term in promptHotwords {
            let t = term.replacingOccurrences(of: ",", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            if result.count >= 25 || charBudget + t.count > 240 {
                break
            }
            result.append(t)
            charBudget += t.count + 1
        }
        return result.joined(separator: ",")
    }

    func apply(to rawText: String, removeFillers: Bool = false) -> String {
        // Strip SenseVoice metadata tags like <|zh|><|NEUTRAL|><|Speech|><|withitn|>
        var out = rawText.replacingOccurrences(
            of: #"<\|[^|]+\|>"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        if removeFillers {
            out = Self.stripChineseFillers(out)
        }

        // Exact rules sorted longest-first
        let exactRules = rules
            .filter { !$0.isRegex && !$0.source.isEmpty }
            .sorted { $0.source.count > $1.source.count }

        for rule in exactRules {
            let escaped = NSRegularExpression.escapedPattern(for: rule.source)
            let isASCII = rule.source.unicodeScalars.allSatisfy { $0.isASCII }
            let pattern = isASCII
                ? "(?<![A-Za-z0-9_])\(escaped)(?![A-Za-z0-9_])"
                : escaped
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(out.startIndex..., in: out)
                let template = NSRegularExpression.escapedTemplate(for: rule.target)
                out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: template)
            }
        }

        // Regex rules
        for rule in rules where rule.isRegex && !rule.source.isEmpty {
            if let regex = try? NSRegularExpression(pattern: rule.source, options: [.caseInsensitive]) {
                let range = NSRange(out.startIndex..., in: out)
                out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: rule.target)
            }
        }

        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Conservative removal of hesitation fillers ("嗯啊", "哎", "呃", "那个", "就是说", "然后呢")
    /// and choppy pause punctuation without altering real semantics or English terms.
    private static func stripChineseFillers(_ text: String) -> String {
        var s = text
        let patterns: [(String, String)] = [
            // 1. Collapse spoken hesitation stutters (e.g. "那个，那个" -> "那个")
            (#"(那个|这个|就是|然后|就是说)[，,、\s]+\1(?=[，,、\s]|$)"#, "$1"),
            // 2. Leading hesitation particles followed by comma/pause (keep expressive 啊？/哎！)
            (#"^(?:嗯+啊*|呃+啊*|额+啊*|啊+|哎+|唉+|诶+|欸+|哦+|嘶+|那个|就是说|然后呢|怎么说呢)[，,、。\s]+"#, ""),
            // 3. Mid-sentence isolated hesitation particles surrounded by punctuation
            (#"([，,。！？；;、])\s*(?:嗯+啊*|呃+啊*|额+啊*|啊+|哎+|唉+|诶+|欸+|哦+|嘶+|那个|就是说|然后呢|怎么说呢)(?=[，,、。！？；;])"#, "$1"),
            // 4. Trailing isolated filler after comma/pause before sentence end
            (#"[，,、\s]+(?:嗯+啊*|呃+啊*|额+|哎+|唉+|诶+|欸+|哦+)(?=[。！？]?$)"#, ""),
            // 5. Collapse redundant / choppy pause punctuation
            (#"[，,、]+([。！？])"#, "$1"),
            (#"[，,]{2,}"#, "，"),
            (#"[、]{2,}"#, "、"),
            (#"[。]{2,}"#, "。"),
            (#"^[，,、；;\s]+"#, ""),
        ]
        // Run twice so chained fillers like "嗯啊，哎，那个，..." are cleaned cleanly
        for _ in 0..<2 {
            for (pat, repl) in patterns {
                if let regex = try? NSRegularExpression(pattern: pat, options: []) {
                    let range = NSRange(s.startIndex..., in: s)
                    s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: repl)
                }
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
