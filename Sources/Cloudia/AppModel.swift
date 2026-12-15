import AppKit
import Observation

enum Driver: String, CaseIterable, Identifiable, Sendable {
    case grok, claude, codex, mock

    var id: String { rawValue }
}

enum PanelAnchor: String, CaseIterable, Sendable {
    case topLeft, topCenter, topRight
}

enum PrivacyPane: String, Sendable {
    case screen = "Privacy_ScreenCapture"
    case accessibility = "Privacy_Accessibility"
    case microphone = "Privacy_Microphone"
    case speech = "Privacy_SpeechRecognition"

    var title: String {
        switch self {
        case .screen: "화면 기록"
        case .accessibility: "손쉬운 사용"
        case .microphone: "마이크"
        case .speech: "음성 인식"
        }
    }
}

enum AskKind: Equatable, Sendable {
    case decision(action: Action, description: String)
    case reply
    case secure
}

struct AskRequest: Equatable, Sendable {
    var question: String
    var detail: String
    var kind: AskKind
}

enum Phase: Equatable, Sendable {
    case idle
    case listening
    case thinking
    case acting
    case yielded
    case asking(AskRequest)
    case ended(ok: Bool, message: String)
}

struct PanelMetrics: Equatable, Sendable {
    var width: Double
    var height: Double
}

enum AskAnswer: Equatable, Sendable {
    case allow
    case deny
    case reply(String)
    case secureContinue
    case stop
}

@MainActor
@Observable
final class AppModel {
    static let speedNotice = "Cloudia는 한 동작마다 몇 초에서 수십 초를 생각합니다. 실시간으로 화면을 보는 Skydive보다 훨씬 느립니다."
    static let privacyNotice = "화면 이미지는 Cloudia가 저장하거나 올리지 않습니다. 다만 선택한 CLI(grok, claude, codex)는 답을 얻으려고 이미지를 각 회사 서버로 보냅니다."

    private let defaults: UserDefaults

    var phase: Phase = .idle
    var driver: Driver {
        didSet { defaults.set(driver.rawValue, forKey: "driver") }
    }
    var anchor: PanelAnchor {
        didSet { defaults.set(anchor.rawValue, forKey: "panelAnchor") }
    }
    var draft = ""
    var replyDraft = ""
    var expanded = false
    var showsIntro: Bool
    var showsPermissions = false
    var sayLine = ""
    var notice = ""
    var taskText = ""
    var allowsKey = true
    var hostName: String
    var voiceAvailable: Bool

    private var askContinuation: CheckedContinuation<AskAnswer, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedDriver = defaults.string(forKey: "driver") ?? Driver.claude.rawValue
        driver = Driver(rawValue: storedDriver) ?? .claude
        let storedAnchor = defaults.string(forKey: "panelAnchor") ?? PanelAnchor.topCenter.rawValue
        anchor = PanelAnchor(rawValue: storedAnchor) ?? .topCenter
        showsIntro = !defaults.bool(forKey: "didShowIntro")
        let host = Self.host()
        hostName = host.name
        voiceAvailable = host.voice
    }

    var canStart: Bool {
        switch phase {
        case .idle, .ended:
            true
        default:
            false
        }
    }

    var metrics: PanelMetrics {
        if !expanded {
            return PanelMetrics(width: 44, height: 44)
        }
        if showsPermissions {
            return PanelMetrics(width: 420, height: 200)
        }
        switch phase {
        case .idle, .listening:
            return PanelMetrics(width: 420, height: 132 + inputExtra)
        case .thinking, .acting, .yielded:
            return PanelMetrics(width: 420, height: 52)
        case .asking:
            return PanelMetrics(width: 420, height: 168)
        case .ended:
            return PanelMetrics(width: 420, height: 96)
        }
    }

    var statusLine: String {
        let state: String
        switch phase {
        case .thinking:
            state = "생각 중"
        case .acting:
            state = "움직이는 중"
        case .yielded:
            state = "사용자가 조작 중"
        case .asking:
            state = "확인 대기"
        default:
            return driver.rawValue
        }
        return "\(state) · \(driver.rawValue)"
    }

    var voiceNotice: String {
        guard !voiceAvailable else { return "" }
        return "\(hostName)에서는 음성을 쓸 수 없습니다. Ghostty에서 swift run으로 실행하면 쓸 수 있습니다."
    }

    func expand() {
        expanded = true
        allowsKey = true
    }

    func dismissIntro() {
        showsIntro = false
        defaults.set(true, forKey: "didShowIntro")
    }

    func submitDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000, canStart else { return }
        taskText = text
        start()
    }

    func start() {
        guard canStart else { return }
    }

    func stop() {
        resumeAsk(.stop)
        switch phase {
        case .idle, .ended:
            break
        default:
            phase = .ended(ok: false, message: "중지됨")
        }
    }

    func newTask() {
        guard case .ended = phase else { return }
        phase = .idle
        sayLine = ""
        notice = ""
        taskText = ""
        draft = ""
        expanded = true
        allowsKey = true
    }

    func allow() { resumeAsk(.allow) }
    func deny() { resumeAsk(.deny) }
    func sendReply() {
        let text = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        replyDraft = ""
        resumeAsk(.reply(text))
    }
    func continueAfterSecure() { resumeAsk(.secureContinue) }

    func waitForAsk() async -> AskAnswer {
        await withCheckedContinuation { continuation in
            askContinuation = continuation
        }
    }

    func openSettings(_ pane: PrivacyPane) {
        let root = "x-apple.systempreferences:com.apple.preference.security"
        let specific = URL(string: root + "?" + pane.rawValue)
        let fallback = URL(string: root)
        if let specific, NSWorkspace.shared.open(specific) {
            return
        }
        if let fallback {
            NSWorkspace.shared.open(fallback)
        }
        notice = "\(pane.title) 항목을 켜 주세요."
    }

    private var inputExtra: Double {
        var extra = 0.0
        if showsIntro { extra += 86 }
        if !voiceAvailable { extra += 36 }
        return extra
    }

    private func resumeAsk(_ answer: AskAnswer) {
        let continuation = askContinuation
        askContinuation = nil
        continuation?.resume(returning: answer)
    }

    private static func host() -> (name: String, voice: Bool) {
        guard let id = ProcessInfo.processInfo.environment["__CFBundleIdentifier"], !id.isEmpty else {
            return ("터미널 앱", false)
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            return (id, false)
        }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") {
            name = String(name.dropLast(4))
        }
        let bundle = Bundle(url: url)
        let microphone = bundle?.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        let speech = bundle?.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String
        let voice = !(microphone ?? "").isEmpty && !(speech ?? "").isEmpty
        return (name, voice)
    }
}
