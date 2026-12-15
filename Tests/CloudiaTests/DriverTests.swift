import Foundation
import Testing

@testable import Cloudia

struct DriverTests {
    private let work = URL(fileURLWithPath: "/Users/jthefloor/Library/Caches/Cloudia/work")
    private let session = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"

    @Test func grokArgumentsMatchTheSpec() {
        #expect(Driver.grok.arguments(work: work, sessionID: session) == [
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
            "--system-prompt-file", work.appending(path: "system.txt").path,
            "--session-id", session,
        ])
    }

    @Test func claudeArgumentsMatchTheSpec() {
        #expect(Driver.claude.arguments(work: work, sessionID: session) == [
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
        ])
    }

    @Test func codexArgumentsMatchTheSpec() {
        #expect(Driver.codex.arguments(work: work, sessionID: session) == [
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
            "-i", work.appending(path: "screen.jpg").path,
            "-o", work.appending(path: "last.txt").path,
            "-",
        ])
    }

    @Test func argumentsOmitUnsafeFlags() {
        for driver in [Driver.grok, .claude, .codex] {
            let args = driver.arguments(work: work, sessionID: session)
            #expect(!args.contains("--dangerously-skip-permissions"))
            #expect(!args.contains("--yolo"))
            #expect(args.allSatisfy { !$0.contains("dangerously-skip-permissions") && !$0.contains("yolo") })
        }
    }

    @Test func claudeResultUsesTheLastResultLine() {
        let stdout = """
        {"type":"assistant","message":{"content":[{"type":"text","text":"ignore"}]}}
        not json
        {"type":"result","result":null}
        {"type":"result","result":"first"}
        {"type":"result","result":"{\\"say\\":\\"ok\\"}"}
        """
        #expect(Driver.claudeResult(from: stdout) == "{\"say\":\"ok\"}")
        #expect(Driver.claudeResult(from: "{\"type\":\"assistant\"}\n") == nil)
    }

    @Test func claudeInputIsOneJSONLine() throws {
        let data = try Driver.claudeInput(prompt: "hi \"there\"", image: Data([0x00, 0xFF]))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.hasSuffix("\n"))
        #expect(!text.dropLast().contains("\n"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let message = try #require(object["message"] as? [String: Any])
        let content = try #require(message["content"] as? [[String: Any]])
        let source = try #require(content[0]["source"] as? [String: Any])
        #expect(source["data"] as? String == Data([0x00, 0xFF]).base64EncodedString())
        #expect((content[1]["text"] as? String) == "hi \"there\"")
    }

    @Test func grokSessionNameEncodesSlashesOnly() {
        #expect(
            Driver.grokSessionDirectoryName(workPath: "/Users/jthefloor/Library/Caches/Cloudia/work")
                == "%2FUsers%2Fjthefloor%2FLibrary%2FCaches%2FCloudia%2Fwork"
        )
        #expect(Driver.grokSessionDirectoryName(workPath: "/tmp/a b") == "%2Ftmp%2Fa b")
    }

    @Test func turnPromptMatchesTheLayout() throws {
        let element = ScreenReader.Element(role: "AXButton", label: "Reload", x: 1020, y: 60, w: 28, h: 28)
        let text = Prompt.turn(
            task: "안녕",
            screen: ValidationBox(x: 0, y: 0, width: 1512, height: 982),
            frontmost: "Safari",
            cursor: CGPoint(x: 640, y: 92),
            blocked: ValidationBox(x: 546, y: 41, width: 420, height: 52),
            driver: .claude,
            screenshotPath: "/tmp/screen.jpg",
            elements: [element],
            history: (1...10).map { "T\($0)" },
            previousError: nil
        )
        #expect(text.contains("TASK\n안녕\n"))
        #expect(text.contains("size: 1512x982"))
        #expect(text.contains("frontmost app: Safari"))
        #expect(text.contains("agent cursor: 640,92"))
        #expect(text.contains("BLOCKED AREA (Cloudia panel): 546,41,420,52"))
        #expect(text.contains("screenshot: attached"))
        #expect(text.contains("AXButton \"Reload\" 1020,60,28,28"))
        #expect(!text.contains("PREVIOUS ERROR"))
        let lines = text.components(separatedBy: "\n")
        #expect(lines.contains("T3"))
        #expect(lines.contains("T10"))
        #expect(!lines.contains("T1"))
        #expect(!lines.contains("T2"))

        let grok = Prompt.turn(
            task: "안녕",
            screen: ValidationBox(x: 0, y: 0, width: 1512, height: 982),
            frontmost: "Safari",
            cursor: CGPoint(x: 1, y: 2),
            blocked: ValidationBox(x: 0, y: 0, width: 1, height: 1),
            driver: .grok,
            screenshotPath: "/tmp/screen.jpg",
            elements: [],
            history: [],
            previousError: "bad json"
        )
        #expect(grok.contains("screenshot: read this file once with read_file: /tmp/screen.jpg"))
        #expect(grok.contains("PREVIOUS ERROR\nbad json"))
        let spec = try String(contentsOf: specURL(), encoding: .utf8)
        let start = try #require(spec.range(of: "You are the decision module"))
        let end = try #require(spec.range(of: "Use \"done\" only when the screenshot shows the task is finished."))
        #expect(Prompt.system == String(spec[start.lowerBound..<end.upperBound]))
    }

    private func specURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "docs/SPEC.md")
    }
}
