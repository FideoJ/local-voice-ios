import Foundation

@MainActor
final class AppLogger: ObservableObject {
    static let shared = AppLogger()

    @Published private(set) var entries: [String] = []
    private let maxEntries = 200
    private let formatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    private init() {}

    func info(_ message: String) {
        append(level: "INFO", message: message)
    }

    func warn(_ message: String) {
        append(level: "WARN", message: message)
    }

    func error(_ message: String) {
        append(level: "ERR", message: message)
    }

    nonisolated static func log(_ level: String, _ message: String) {
        Task { @MainActor in
            AppLogger.shared.append(level: level, message: message)
        }
    }

    private func append(level: String, message: String) {
        let line = "[\(formatter.string(from: Date()))] [\(level)] \(message)"
        entries.append(line)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    func clear() {
        entries.removeAll()
    }

    var fullText: String {
        entries.joined(separator: "\n")
    }
}
