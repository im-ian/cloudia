import Foundation

/// 한 문장으로 끝나는 일은 모델에 묻지 않고 여기서 정한다.
enum LocalStep {
    enum Intent: Equatable, Sendable {
        case launch(String)
        case click(String)
        case type(String)
        case key(String)
    }

    static func intent(of task: String) -> Intent? {
        let text = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 80, !text.contains("\n") else { return nil }
        if let combo = keyCombo(text) { return .key(combo) }
        if let name = launchName(text) { return .launch(name) }
        if let label = clickLabel(text) { return .click(label) }
        if let typed = typedText(text) { return .type(typed) }
        return nil
    }

    static func clickPoint(
        label: String,
        elements: [ScreenReader.Element],
        blocked: ValidationBox
    ) -> (x: Double, y: Double)? {
        let needle = normalize(label)
        guard needle.count >= 2 else { return nil }
        let hits = elements.filter { element in
            let centerX = Double(element.x) + Double(element.w) / 2
            let centerY = Double(element.y) + Double(element.h) / 2
            guard !blocked.contains(centerX, centerY) else { return false }
            return normalize(element.label) == needle
        }
        guard hits.count == 1, let hit = hits.first else { return nil }
        return (Double(hit.x) + Double(hit.w) / 2, Double(hit.y) + Double(hit.h) / 2)
    }

    static func openApp(_ name: String) async -> Bool {
        for candidate in candidates(name) {
            if await runOpen(candidate) { return true }
        }
        return false
    }

    private static let apps = [
        "사파리": "Safari",
        "메모": "Notes",
        "크롬": "Google Chrome",
        "파인더": "Finder",
        "터미널": "Terminal",
        "캘린더": "Calendar",
        "메일": "Mail",
        "음악": "Music",
        "사진": "Photos",
        "미리보기": "Preview",
        "시스템 설정": "System Settings",
        "설정": "System Settings",
    ]

    private static func candidates(_ name: String) -> [String] {
        var names: [String] = []
        if let mapped = apps[name] { names.append(mapped) }
        names.append(name)
        if name.hasSuffix(" 앱") {
            let bare = String(name.dropLast(2)).trimmingCharacters(in: .whitespaces)
            if let mapped = apps[bare] { names.append(mapped) }
            if !bare.isEmpty { names.append(bare) }
        }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    private static func runOpen(_ name: String) async -> Bool {
        let box = OpenBox()
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                process.arguments = ["-a", name]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    process.waitUntilExit()
                    box.ok = process.terminationStatus == 0
                } catch {
                    box.ok = false
                }
                continuation.resume(returning: box.ok)
            }
        }
    }

    private static func launchName(_ text: String) -> String? {
        let english = #"(?i)^(?:please\s+)?(?:open|launch|start)\s+(.+)$"#
        let korean = #"^(.+?)(?:을|를)?\s*(?:열어\s*줘|열어줘|열어\s*주세요|열어|띄워\s*줘|띄워줘|띄워|실행해\s*줘|실행해줘|실행해\s*주세요|실행해|실행|켜\s*줘|켜줘|켜\s*주세요|켜)$"#
        guard let name = capture(text, english) ?? capture(text, korean) else { return nil }
        let cleaned = name.trimmingCharacters(in: .whitespaces)
        guard plain(cleaned) else { return nil }
        return cleaned
    }

    private static func clickLabel(_ text: String) -> String? {
        let korean = #"^(.+?)(?:\s*버튼)?(?:을|를)?\s*(?:눌러\s*줘|눌러줘|눌러\s*주세요|눌러|클릭해\s*줘|클릭해줘|클릭해|클릭)$"#
        let english = #"(?i)^(?:please\s+)?(?:click|press|tap)\s+(.+)$"#
        guard var label = capture(text, korean) ?? capture(text, english) else { return nil }
        label = label.trimmingCharacters(in: .whitespaces)
        if label.hasSuffix(" 버튼") {
            label = String(label.dropLast(3)).trimmingCharacters(in: .whitespaces)
        }
        guard plain(label) else { return nil }
        return label
    }

    private static func typedText(_ text: String) -> String? {
        let korean = #"^(.+?)(?:이라고|라고)?\s*(?:입력해\s*줘|입력해줘|입력해\s*주세요|입력해|입력|써\s*줘|써줘|적어\s*줘|적어줘)$"#
        let english = #"(?i)^(?:please\s+)?type\s+(.+)$"#
        guard let typed = capture(text, korean) ?? capture(text, english) else { return nil }
        let cleaned = typed.trimmingCharacters(in: .whitespaces)
        guard (1...200).contains(cleaned.count), plain(cleaned) else { return nil }
        return cleaned
    }

    private static func keyCombo(_ text: String) -> String? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for suffix in [" 눌러줘", " 눌러 줘", " 눌러", " please"] {
            if raw.hasSuffix(suffix) { raw.removeLast(suffix.count) }
        }
        raw = raw.replacingOccurrences(of: "command", with: "cmd")
        raw = raw.replacingOccurrences(of: "ctrl", with: "control")
        raw = raw.replacingOccurrences(of: "opt", with: "option")
        raw = raw.replacingOccurrences(of: "alt", with: "option")
        raw = raw.replacingOccurrences(of: " ", with: "")
        guard parseKeyCombo(raw) != nil else { return nil }
        return raw
    }

    private static func plain(_ text: String) -> Bool {
        guard (1...40).contains(text.count) else { return false }
        let blocked = ["그리고", "해서", "하고 ", "열고", "눌러", " then ", " and "]
        return !blocked.contains { text.localizedStandardContains($0) }
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func capture(_ text: String, _ pattern: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = expression.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let hit = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[hit])
    }
}

private final class OpenBox: @unchecked Sendable {
    var ok = false
}
