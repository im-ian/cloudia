import Foundation

struct TaskLog: Sendable {
    var fileURL: URL

    static func live() -> TaskLog {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return TaskLog(fileURL: base.appending(path: "Cloudia/tasks.log"))
    }

    enum Event: String, Sendable {
        case start, turn, ask, answer, error, end
    }

    struct Entry: Sendable {
        var task: String
        var driver: String
        var event: Event
        var text: String
        var actions: [Action]
    }

    func append(_ entry: Entry) throws {
        let object: [String: Any] = [
            "ts": timestamp(),
            "task": SafetyGuard.redact(entry.task),
            "driver": entry.driver,
            "event": entry.event.rawValue,
            "text": SafetyGuard.redact(entry.text),
            "actions": entry.actions.map { SafetyGuard.redact($0.logText()) },
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try ensureFile()
        let handle = try FileHandle(forWritingTo: fileURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data + Data([0x0A]))
    }

    func trimIfNeeded() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let data = try Data(contentsOf: fileURL)
        let trimmed = Self.trimmed(data)
        guard trimmed != data else { return }
        try trimmed.write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    static func trimmed(_ data: Data, maxBytes: Int = 1_048_576, keepBytes: Int = 512 * 1024) -> Data {
        guard data.count > maxBytes else { return data }
        let start = data.index(data.endIndex, offsetBy: -keepBytes)
        let tail = data[start...]
        guard let newline = tail.firstIndex(of: 0x0A) else { return Data() }
        return Data(tail[tail.index(after: newline)...])
    }

    private func ensureFile() throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date())
    }
}
