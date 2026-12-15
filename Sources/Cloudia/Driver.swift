import Darwin
import Foundation

enum DriverError: Error, Equatable {
    case missingCLI
    case failed(String)
    case parseFailure
}

// Process는 Sendable이 아니라서 대기와 Stop이 같은 상자를 쓴다.
final class DriverChild: @unchecked Sendable {
    let process = Process()
}

extension Driver {
    func arguments(work: URL, sessionID: String) -> [String] {
        let system = work.appending(path: "system.txt").path
        let screen = work.appending(path: "screen.jpg").path
        let last = work.appending(path: "last.txt").path
        switch self {
        case .grok:
            return [
                "grok", "-p",
                "--model", "grok-4.7",
                "--reasoning-effort", "xhigh",
                "--output-format", "plain",
                "--no-subagents",
                "--disable-web-search",
                "--tools", "read_file",
                "--disallowed-tools", "search_tool,use_tool",
                "--permission-mode", "default",
                "--max-turns", "3",
                "--no-memory",
                "--no-plan",
                "--system-prompt-file", system,
                "--session-id", sessionID,
            ]
        case .claude:
            return [
                "claude",
                "--model", "fable",
                "-p",
                "--input-format", "stream-json",
                "--output-format", "stream-json",
                "--verbose",
                "--tools", "",
                "--safe-mode",
                "--no-session-persistence",
                "--permission-mode", "dontAsk",
            ]
        case .codex:
            return [
                "codex", "exec",
                "--skip-git-repo-check",
                "--ephemeral",
                "-s", "read-only",
                "--disable", "shell_tool",
                "--disable", "hooks",
                "--disable", "plugins",
                "--disable", "apps",
                "--disable", "browser_use",
                "--disable", "computer_use",
                "--color", "never",
                "-i", screen,
                "-o", last,
                "-",
            ]
        case .mock:
            return []
        }
    }

    static func claudeResult(from stdout: String) -> String? {
        var found: String?
        for line in stdout.components(separatedBy: "\n") {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (object["type"] as? String) == "result",
                  let result = object["result"] as? String else { continue }
            found = result
        }
        return found
    }

    static func claudeInput(prompt: String, image: Data) throws -> Data {
        let object: [String: Any] = [
            "type": "user",
            "message": [
                "role": "user",
                "content": [
                    [
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": "image/jpeg",
                            "data": image.base64EncodedString(),
                        ],
                    ],
                    [
                        "type": "text",
                        "text": prompt,
                    ],
                ],
            ],
        ]
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        return data
    }

    static func grokSessionDirectoryName(workPath: String) -> String {
        workPath.replacingOccurrences(of: "/", with: "%2F")
    }

    static func removeGrokSessions(workPath: String) async {
        let name = grokSessionDirectoryName(workPath: workPath)
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".grok/sessions", directoryHint: .isDirectory)
            .appending(path: name, directoryHint: .isDirectory)
        guard folder.lastPathComponent == name else { return }
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return
        }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        for child in children {
            guard UUID(uuidString: child.lastPathComponent) != nil else { continue }
            let directory = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard directory else { continue }
            await deleteGrokSession(child.lastPathComponent)
            try? FileManager.default.removeItem(at: child.appending(path: "prompt_history.jsonl"))
        }
        try? FileManager.default.removeItem(at: folder.appending(path: "prompt_history.jsonl"))
    }

    static func execute(
        _ driver: Driver,
        child: DriverChild,
        work: URL,
        turn: String,
        system: String
    ) async throws -> String {
        let sessionID = UUID().uuidString.lowercased()
        let stdin = try input(driver, work: work, turn: turn, system: system)
        let stdinURL = work.appending(path: "stdin.txt")
        let stdoutURL = work.appending(path: "stdout.txt")
        let stderrURL = work.appending(path: "stderr.txt")
        try stdin.write(to: stdinURL)
        FileManager.default.createFile(atPath: stdoutURL.path, contents: Data())
        FileManager.default.createFile(atPath: stderrURL.path, contents: Data())
        let inputHandle = try FileHandle(forReadingFrom: stdinURL)
        let outputHandle = try FileHandle(forWritingTo: stdoutURL)
        let errorHandle = try FileHandle(forWritingTo: stderrURL)
        defer {
            try? inputHandle.close()
            try? outputHandle.close()
            try? errorHandle.close()
        }
        let process = child.process
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = driver.arguments(work: work, sessionID: sessionID)
        process.currentDirectoryURL = work
        process.standardInput = inputHandle
        process.standardOutput = outputHandle
        process.standardError = errorHandle
        let (code, timedOut) = try await wait(process, timeout: .seconds(180))
        let stderr = (try? String(contentsOf: stderrURL, encoding: .utf8)) ?? ""
        if code == 127 {
            throw DriverError.missingCLI
        }
        if driver == .grok, stderr.contains("max turns reached") {
            throw DriverError.parseFailure
        }
        if timedOut || code != 0 {
            let tail = String(stderr.suffix(300))
            let cleaned = SafetyGuard.redact(tail).trimmingCharacters(in: .whitespacesAndNewlines)
            throw DriverError.failed(cleaned.isEmpty ? "종료 코드 \(code)" : cleaned)
        }
        return try response(driver, work: work, stdoutURL: stdoutURL)
    }

    static func stop(_ child: DriverChild) {
        halt(child)
    }

    private static func input(_ driver: Driver, work: URL, turn: String, system: String) throws -> Data {
        switch driver {
        case .grok:
            try system.write(to: work.appending(path: "system.txt"), atomically: true, encoding: .utf8)
            return Data((turn + "\n").utf8)
        case .claude:
            let image = try Data(contentsOf: work.appending(path: "screen.jpg"))
            return try claudeInput(prompt: system + "\n\n" + turn, image: image)
        case .codex:
            return Data((system + "\n\n" + turn + "\n").utf8)
        case .mock:
            throw DriverError.missingCLI
        }
    }

    private static func response(_ driver: Driver, work: URL, stdoutURL: URL) throws -> String {
        switch driver {
        case .grok:
            return (try? String(contentsOf: stdoutURL, encoding: .utf8)) ?? ""
        case .claude:
            let stdout = (try? String(contentsOf: stdoutURL, encoding: .utf8)) ?? ""
            guard let result = claudeResult(from: stdout) else { throw DriverError.parseFailure }
            return result
        case .codex:
            let last = work.appending(path: "last.txt")
            guard FileManager.default.fileExists(atPath: last.path),
                  let text = try? String(contentsOf: last, encoding: .utf8) else {
                throw DriverError.parseFailure
            }
            return text
        case .mock:
            throw DriverError.missingCLI
        }
    }

    private static func deleteGrokSession(_ uuid: String) async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["grok", "sessions", "delete", uuid]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        _ = try? await wait(process, timeout: .seconds(30))
    }

    private static func wait(_ process: Process, timeout: Duration) async throws -> (Int32, Bool) {
        let child = DriverChildBox(process)
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Int32?.self) { group in
                group.addTask {
                    try await exitCode(process)
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    return nil
                }
                guard let first = try await group.next() else { throw CancellationError() }
                if let code = first {
                    group.cancelAll()
                    return (code, false)
                }
                halt(child)
                var code: Int32 = -1
                if let next = try await group.next(), let value = next {
                    code = value
                }
                group.cancelAll()
                return (code, true)
            }
        } onCancel: { @Sendable in
            halt(child)
        }
    }

    private static func exitCode(_ process: Process) async throws -> Int32 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { @Sendable process in
                cont.resume(returning: process.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                cont.resume(throwing: error)
            }
        }
    }

    private static func halt(_ child: DriverChild) {
        halt(DriverChildBox(child.process))
    }

    private static func halt(_ box: DriverChildBox) {
        guard box.process.isRunning else { return }
        box.process.terminate()
        Task {
            try? await Task.sleep(for: .seconds(2))
            if box.process.isRunning {
                kill(box.process.processIdentifier, SIGKILL)
            }
        }
    }
}

private final class DriverChildBox: @unchecked Sendable {
    let process: Process
    init(_ process: Process) { self.process = process }
}
