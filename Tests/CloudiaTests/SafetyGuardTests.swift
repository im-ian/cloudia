import Foundation
import Testing

@testable import Cloudia

struct SafetyGuardTests {
    private let click = Action.click(x: 10, y: 10)

    @Test func koreanSendRequiresConfirmButExportDoesNot() {
        #expect(decide(click, label: "보내기") == .confirm)
        #expect(decide(click, label: "내보내기") == .allow)
        #expect(decide(click, label: "파일 내보내기") == .allow)
        #expect(decide(click, label: "내보내기 보내기") == .confirm)
    }

    @Test func englishWordBoundary() {
        #expect(decide(click, label: "Post") == .confirm)
        #expect(decide(click, label: "Posture") == .allow)
        #expect(decide(click, label: "Empty Trash") == .confirm)
        #expect(decide(click, label: "sending") == .allow)
    }

    @Test func terminalReturnAndSecureType() {
        #expect(decide(.key(combo: "return"), appID: "com.apple.Terminal") == .confirm)
        #expect(decide(.key(combo: "return"), appID: "com.mitchellh.ghostty") == .confirm)
        #expect(decide(.key(combo: "return"), appID: "com.apple.Safari") == .allow)
        #expect(decide(.key(combo: "shift+return"), appID: "com.apple.Terminal") == .allow)
        #expect(decide(.key(combo: "return"), appID: "com.apple.mail") == .confirm)
        #expect(decide(.key(combo: "cmd+return"), appID: "com.apple.Safari") == .confirm)
        #expect(decide(.key(combo: "cmd+delete")) == .confirm)
        #expect(decide(.key(combo: "cmd+shift+delete")) == .confirm)
        #expect(decide(.key(combo: "cmd+option+delete")) == .confirm)
        #expect(decide(.key(combo: "delete")) == .allow)
        #expect(decide(.type(text: "secret"), isSecure: true) == .blockSecure)
        #expect(decide(.type(text: "secret"), isSecure: false) == .allow)
        #expect(decide(click, label: "일반", appID: "com.apple.systempreferences") == .confirm)
        #expect(decide(.drag(x: 1, y: 1, toX: 2, toY: 2), label: "휴지통", labelIsDragDestination: true) == .confirm)
        #expect(decide(click, label: "휴지통") == .allow)
        #expect(decide(.drag(x: 1, y: 1, toX: 2, toY: 2), label: "Trash", labelIsDragDestination: true) == .confirm)
    }

    @Test func redactsEachSecretKind() {
        #expect(SafetyGuard.redact("sk-abc123") == "[가림]")
        #expect(SafetyGuard.redact("ghp_abc") == "[가림]")
        #expect(SafetyGuard.redact("gho_abc") == "[가림]")
        #expect(SafetyGuard.redact("ghs_abc") == "[가림]")
        #expect(SafetyGuard.redact("github_pat_abc") == "[가림]")
        #expect(SafetyGuard.redact("xoxb-123-abc") == "[가림]")
        #expect(SafetyGuard.redact("xoxp-123-abc") == "[가림]")
        #expect(SafetyGuard.redact("xai-abc") == "[가림]")
        #expect(SafetyGuard.redact("AKIAIOSFODNN7EXAMPLE") == "[가림]")
        #expect(SafetyGuard.redact("Bearer secret-value") == "Bearer [가림]")
        #expect(SafetyGuard.redact("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.signature") == "[가림]")
        #expect(SafetyGuard.redact("password=hunter2") == "password=[가림]")
        #expect(SafetyGuard.redact("passwd: hunter2") == "passwd: [가림]")
        #expect(SafetyGuard.redact("token hunter2") == "token [가림]")
        #expect(SafetyGuard.redact("secret=hunter2") == "secret=[가림]")
        #expect(SafetyGuard.redact("비밀번호: 1234") == "비밀번호: [가림]")
        #expect(SafetyGuard.redact("암호=abcd") == "암호=[가림]")
        #expect(SafetyGuard.redact("토큰 abc") == "토큰 [가림]")
        #expect(SafetyGuard.redact("인증번호 999") == "인증번호 [가림]")
        #expect(SafetyGuard.redact(String(repeating: "ab", count: 16)) == "[가림]")
        #expect(SafetyGuard.redact(String(repeating: "a+", count: 16)) == "[가림]")
        #expect(SafetyGuard.redact("4111111111111111") == "[가림]")
        #expect(SafetyGuard.redact("4111-1111-1111-1111") == "[가림]")
        #expect(SafetyGuard.redact("4111 1111 1111 1111") == "[가림]")
        #expect(SafetyGuard.redact("123456789012") == "123456789012")
        #expect(SafetyGuard.redact("12345678901234567890") == "12345678901234567890")
        #expect(SafetyGuard.redact("검색창을 누릅니다.") == "검색창을 누릅니다.")
    }

    @Test func logStoresCountsAndTrims() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "cloudia-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = TaskLog(fileURL: directory.appending(path: "tasks.log"))
        try log.append(
            TaskLog.Entry(
                task: "password=hunter2",
                driver: "mock",
                event: .turn,
                text: "sk-secretvalue",
                actions: [.type(text: "안녕"), .click(x: 1, y: 2)]
            )
        )
        let raw = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(raw.contains("password=[가림]"))
        #expect(raw.contains("type(2자)"))
        #expect(raw.contains("click(1,2)"))
        #expect(!raw.contains("안녕"))
        #expect(!raw.contains("hunter2"))
        #expect(!raw.contains("sk-secretvalue"))
        let object = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["actions", "driver", "event", "task", "text", "ts"])
        let mode = try FileManager.default.attributesOfItem(atPath: log.fileURL.path)[.posixPermissions] as? Int
        #expect(mode.map { $0 & 0o777 } == 0o600)

        var blob = Data(repeating: 0x41, count: 700_000)
        blob.append(Data("\nKEEP-THIS\n".utf8))
        blob.append(Data(repeating: 0x42, count: 400_000))
        let trimmed = TaskLog.trimmed(blob)
        let text = String(decoding: trimmed, as: UTF8.self)
        #expect(text.hasPrefix("KEEP-THIS"))
        #expect(!text.contains("A"))
        #expect(TaskLog.trimmed(Data("small\n".utf8)) == Data("small\n".utf8))
    }

    private func decide(
        _ action: Action,
        label: String? = nil,
        appID: String? = nil,
        isSecure: Bool = false,
        labelIsDragDestination: Bool = false
    ) -> SafetyVerdict {
        SafetyGuard.verdict(
            action: action,
            label: label,
            appID: appID,
            isSecure: isSecure,
            labelIsDragDestination: labelIsDragDestination
        )
    }
}
