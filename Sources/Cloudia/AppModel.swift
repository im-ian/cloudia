import AppKit
import Carbon.HIToolbox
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
    let overlay: CursorOverlay
    let executor: InputExecutor
    let monitor: UserInputMonitor
    let mock: MockDriver
    let voiceInput = VoiceInput()
    let workURL: URL
    let taskLog: TaskLog
    let presentsUI: Bool
    let cleansGrokSessions: Bool
    var postsEvents: Bool
    weak var panel: BotPanel?
    var loopTask: Task<Void, Never>?
    var performed: [Action] = []
    var historyLines: [String] = []
    var previousError: String?
    private var latestElements: [ScreenReader.Element] = []
    var autoAnswer: (() -> AskAnswer)?
    private var cli: DriverChild?
    private var observers: [NSObjectProtocol] = []
    private var activeTask = ""

    var phase: Phase = .idle
    var driver: Driver {
        didSet { defaults.set(driver.rawValue, forKey: "driver") }
    }
    var autoApprove: Bool {
        didSet { defaults.set(autoApprove, forKey: "autoApprove") }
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
    var screenGranted = false
    var accessibilityGranted = false

    private var askContinuation: CheckedContinuation<AskAnswer, Never>?

    init(
        defaults: UserDefaults = .standard,
        workURL: URL? = nil,
        logURL: URL? = nil,
        presentsUI: Bool = true,
        postsEvents: Bool = true,
        cleansGrokSessions: Bool = true
    ) {
        self.defaults = defaults
        let overlay = CursorOverlay()
        overlay.presentsWindow = presentsUI
        self.overlay = overlay
        let executor = InputExecutor(postsEvents: postsEvents, overlay: overlay)
        self.executor = executor
        let monitor = UserInputMonitor()
        self.monitor = monitor
        executor.monitor = monitor
        self.mock = MockDriver(presentsWindow: presentsUI)
        self.workURL = workURL ?? Self.liveWorkURL()
        self.taskLog = TaskLog(fileURL: logURL ?? TaskLog.live().fileURL)
        self.presentsUI = presentsUI
        self.postsEvents = postsEvents
        self.cleansGrokSessions = cleansGrokSessions
        let storedDriver = defaults.string(forKey: "driver") ?? Driver.claude.rawValue
        driver = Driver(rawValue: storedDriver) ?? .claude
        autoApprove = defaults.bool(forKey: "autoApprove")
        let storedAnchor = defaults.string(forKey: "panelAnchor") ?? PanelAnchor.topCenter.rawValue
        anchor = PanelAnchor(rawValue: storedAnchor) ?? .topCenter
        showsIntro = !defaults.bool(forKey: "didShowIntro")
        let voice = Permissions.voiceAvailability()
        hostName = voice.hostName
        voiceAvailable = voice.enabled
        refreshPermissions()
        monitor.onYield = { [weak self] in self?.noteUserYield() }
        monitor.onStop = { [weak self] in self?.stop() }
        voiceInput.onText = { [weak self] text in
            self?.draft = text
        }
        voiceInput.onDenied = { [weak self] in
            guard let self else { return }
            self.notice = Permissions.microphoneDenied
            if case .listening = self.phase {
                self.phase = .idle
            }
        }
    }

    func voiceDown() {
        guard voiceAvailable else { return }
        guard canStart else { return }
        phase = .listening
        voiceInput.begin(currentDraft: draft)
    }

    func voiceUp() {
        voiceInput.end()
        if case .listening = phase {
            phase = .idle
        }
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
        refreshPermissions()
        panel?.acceptKeyWindow()
    }

    func collapse() {
        expanded = false
        allowsKey = false
        panel?.releaseKeyWindow()
    }

    func togglePanel() {
        if expanded {
            if case .asking = phase {
                panel?.acceptKeyWindow()
                return
            }
            collapse()
        } else {
            expand()
        }
    }

    func focusComposer() {
        guard allowsKey else { return }
        panel?.acceptKeyWindow()
    }

    func refreshPermissions() {
        screenGranted = Permissions.screenGranted()
        accessibilityGranted = Permissions.accessibilityGranted()
    }

    func dismissIntro() {
        showsIntro = false
        defaults.set(true, forKey: "didShowIntro")
    }

    func submitDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000, canStart else { return }
        notice = ""
        taskText = text
        start()
    }

    func start() {
        guard canStart, loopTask == nil else { return }
        let text = taskText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000 else { return }
        loopTask = Task { [weak self] in
            await self?.run(text)
        }
    }

    func stop() {
        resumeAsk(.stop)
        executor.releaseAll()
        monitor.yieldsEnabled = false
        if let cli {
            Driver.stop(cli)
        }
        switch phase {
        case .idle, .ended:
            break
        default:
            phase = .ended(ok: false, message: "중지됨")
        }
        loopTask?.cancel()
    }

    func attach(_ panel: BotPanel) {
        self.panel = panel
    }

    func prepareLaunch() {
        try? taskLog.trimIfNeeded()
        emptyWork()
        cleanupGrokSessions()
        installStops()
        if presentsUI {
            monitor.start()
        }
    }

    func shutdown() {
        stop()
        emptyWork()
        cleanupGrokSessions()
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
        panel?.acceptKeyWindow()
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
        switch pane {
        case .screen:
            Permissions.requestScreen()
        case .accessibility:
            Permissions.requestAccessibility()
        case .microphone, .speech:
            break
        }
        if !Permissions.open(pane) {
            notice = "\(pane.title) 항목을 켜 주세요."
        }
        refreshPermissions()
    }

    private var inputExtra: Double {
        var extra = 0.0
        if showsIntro { extra += 86 }
        if !voiceAvailable || !notice.isEmpty { extra += 36 }
        return extra
    }

    private func resumeAsk(_ answer: AskAnswer) {
        let continuation = askContinuation
        askContinuation = nil
        continuation?.resume(returning: answer)
    }

    private func run(_ task: String) async {
        do {
            try await execute(task)
        } catch is CancellationError {
            if case .ended = phase {} else {
                phase = .ended(ok: false, message: "중지됨")
            }
        } catch {
            if case .ended = phase {} else {
                phase = .ended(ok: false, message: "중지됨")
            }
        }
        monitor.yieldsEnabled = false
        mock.dismiss()
        executor.restoreUserCursor()
        await overlay.hide()
        emptyWork()
        await finishGrokCleanup()
        loopTask = nil
        if case .ended(let ok, let message) = phase {
            log(.end, text: message, actions: [])
            if ok {
                openPrompt(keeping: message)
            }
        }
    }

    private func openPrompt(keeping message: String) {
        phase = .idle
        sayLine = ""
        taskText = ""
        draft = ""
        notice = message
        expanded = true
        allowsKey = true
        panel?.acceptKeyWindow()
    }

    private func execute(_ task: String) async throws {
        activeTask = task
        performed = []
        historyLines = []
        previousError = nil
        mock.resetScript()
        executor.resetYield()
        if driver != .mock {
            refreshPermissions()
            if !screenGranted || !accessibilityGranted {
                showsPermissions = true
                expanded = true
                notice = screenGranted
                    ? Permissions.accessibilityDenied(host: hostName)
                    : Permissions.screenDenied(host: hostName)
                phase = .idle
                return
            }
        }
        if driver == .mock, !accessibilityGranted {
            executor.postsEvents = false
            notice = "입력 권한 없음: 표시만 합니다"
        } else {
            executor.postsEvents = postsEvents
        }
        if driver == .mock {
            mock.present()
        }
        draft = ""
        expanded = true
        showsPermissions = false
        allowsKey = false
        panel?.releaseKeyWindow()
        phase = .thinking
        prepareWork()
        log(.start, text: task, actions: [])
        if driver != .mock, let local = await localTurn(for: task) {
            sayLine = local.say
            if case .stop = try await act(local, turn: 0) {
                return
            }
        }
        var turn = 0
        var failures = 0
        var staleRetries = 0
        while turn < 40 {
            try Task.checkCancellation()
            turn += 1
            executor.resetYield()
            monitor.beginCaptureWatch()
            phase = .thinking
            overlay.setDimmed(true)
            if driver != .mock {
                do {
                    try await captureTurn()
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    refreshPermissions()
                    notice = Permissions.screenDenied(host: hostName)
                    showsPermissions = true
                    phase = .ended(ok: false, message: notice)
                    return
                }
            }
            let response: String
            do {
                response = try await requestTurn()
            } catch is CancellationError {
                throw CancellationError()
            } catch DriverError.parseFailure {
                failures += 1
                let reason = "응답을 해석하지 못했습니다."
                previousError = reason
                log(.error, text: reason, actions: [])
                if failures >= 3 {
                    phase = .ended(ok: false, message: "\(driver.rawValue) 응답을 해석하지 못했습니다.")
                    return
                }
                continue
            } catch DriverError.failed(let message) {
                phase = .ended(ok: false, message: message)
                return
            } catch {
                phase = .ended(ok: false, message: "\(driver.rawValue) CLI를 찾을 수 없습니다.")
                return
            }
            try Task.checkCancellation()
            if monitor.discreteAfterCapture, staleRetries < 2 {
                staleRetries += 1
                try await waitUntilQuiet(1.5)
                continue
            }
            let context = ValidationContext(screen: screenBox(), blocked: blockedBox())
            switch parseTurn(from: response, context: context) {
            case .failure(let reason):
                failures += 1
                previousError = reason
                log(.error, text: reason, actions: [])
                if failures >= 3 {
                    phase = .ended(ok: false, message: "\(driver.rawValue) 응답을 해석하지 못했습니다.")
                    return
                }
            case .success(let parsed):
                failures = 0
                previousError = nil
                sayLine = parsed.say
                try await waitUntilQuiet(1.5)
                try Task.checkCancellation()
                if monitor.discreteAfterCapture, staleRetries < 2 {
                    staleRetries += 1
                    continue
                }
                staleRetries = 0
                switch try await act(parsed, turn: turn) {
                case .next:
                    break
                case .stop:
                    return
                }
            }
        }
        phase = .ended(ok: false, message: "40턴 안에 끝내지 못했습니다.")
    }

    private func localTurn(for task: String) async -> Turn? {
        guard let intent = LocalStep.intent(of: task) else { return nil }
        switch intent {
        case .launch(let name):
            guard await LocalStep.openApp(name) else { return nil }
            let message = "\(name) 앱을 열었어요."
            return Turn(say: message, actions: [.done(text: message)])
        case .click(let label):
            latestElements = ScreenReader.elements(ownPID: ProcessInfo.processInfo.processIdentifier)
            guard let point = LocalStep.clickPoint(label: label, elements: latestElements, blocked: blockedBox()) else {
                return nil
            }
            let message = "\(label) 버튼을 눌렀어요."
            return Turn(
                say: "\(label) 버튼을 누를게요.",
                actions: [.click(x: point.x, y: point.y), .done(text: message)]
            )
        case .type(let text):
            return Turn(say: "입력할게요.", actions: [.type(text: text), .done(text: "입력했어요.")])
        case .key(let combo):
            return Turn(say: "\(combo)를 누를게요.", actions: [.key(combo: combo), .done(text: "\(combo)를 눌렀어요.")])
        }
    }

    private func requestTurn() async throws -> String {
        if driver == .mock {
            return try await mock.respond()
        }
        let child = DriverChild()
        cli = child
        defer { cli = nil }
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        let turn = Prompt.turn(
            task: activeTask,
            screen: screenBox(),
            frontmost: app,
            cursor: overlay.specPoint,
            blocked: blockedBox(),
            driver: driver,
            screenshotPath: workURL.appending(path: "screen.jpg").path,
            elements: latestElements,
            history: historyLines,
            previousError: previousError
        )
        return try await Driver.execute(driver, child: child, work: workURL, turn: turn, system: Prompt.system)
    }

    private enum ActResult {
        case next
        case stop
    }

    private func act(_ parsed: Turn, turn: Int) async throws -> ActResult {
        phase = .acting
        overlay.setDimmed(false)
        monitor.yieldsEnabled = true
        var done: [Action] = []
        for (index, action) in parsed.actions.enumerated() {
            try Task.checkCancellation()
            if executor.yielded {
                try await yieldAndWait()
                return .next
            }
            switch action {
            case .ask(let text, let then):
                monitor.yieldsEnabled = false
                let result = try await resolveAsk(text: text, then: then, done: &done)
                if historyLines.last != "user took control; remaining actions dropped" {
                    historyLines.append(historyLine(turn: turn, say: parsed.say, actions: done))
                }
                log(.turn, text: parsed.say, actions: done)
                if result == .stop { return .stop }
                return .next
            case .done(let text):
                monitor.yieldsEnabled = false
                historyLines.append(historyLine(turn: turn, say: parsed.say, actions: done))
                log(.turn, text: parsed.say, actions: done)
                phase = .ended(ok: true, message: text)
                return .stop
            case .fail(let text):
                monitor.yieldsEnabled = false
                historyLines.append(historyLine(turn: turn, say: parsed.say, actions: done))
                log(.turn, text: parsed.say, actions: done)
                phase = .ended(ok: false, message: text)
                return .stop
            default:
                break
            }
            switch try await approve(action) {
            case .perform:
                do {
                    try await runOne(action)
                    done.append(action)
                } catch InputHalt.yielded {
                    try await yieldAndWait()
                    log(.turn, text: parsed.say, actions: done)
                    return .next
                }
            case .skipToNextTurn:
                monitor.yieldsEnabled = false
                return .next
            case .stop:
                return .stop
            }
            if index + 1 < parsed.actions.count {
                try await pause(0.12)
            }
        }
        monitor.yieldsEnabled = false
        overlay.setDimmed(true)
        historyLines.append(historyLine(turn: turn, say: parsed.say, actions: done))
        log(.turn, text: parsed.say, actions: done)
        phase = .thinking
        return .next
    }

    private enum Approval {
        case perform
        case skipToNextTurn
        case stop
    }

    private func approve(_ action: Action) async throws -> Approval {
        let current = target(for: action)
        switch verdict(for: action, target: current) {
        case .allow:
            return .perform
        case .blockSecure:
            let answer = try await ask(AskRequest(
                question: SafetyGuard.securePrompt,
                detail: "",
                kind: .secure
            ), action: action)
            if answer == .stop { return .stop }
            return .skipToNextTurn
        case .confirm where autoApprove:
            return .perform
        case .confirm:
            let description = action.describe(role: current.role, label: current.label, app: current.appName)
            let answer = try await ask(AskRequest(
                question: description,
                detail: description,
                kind: .decision(action: action, description: description)
            ), action: action)
            switch answer {
            case .allow:
                let again = target(for: action)
                guard again.labels == current.labels, again.appID == current.appID else { return .skipToNextTurn }
                return .perform
            case .deny:
                historyLines.append("user denied: \(description)")
                return .skipToNextTurn
            case .stop:
                return .stop
            case .reply, .secureContinue:
                return .skipToNextTurn
            }
        }
    }

    private func resolveAsk(text: String, then: Action?, done: inout [Action]) async throws -> ActResult {
        if let then, autoApprove {
            do {
                try await runOne(then)
                done.append(then)
            } catch InputHalt.yielded {
                try await yieldAndWait()
            }
            return .next
        }
        if let then {
            let current = target(for: then)
            let description = then.describe(role: current.role, label: current.label, app: current.appName)
            let answer = try await ask(AskRequest(
                question: text,
                detail: description,
                kind: .decision(action: then, description: description)
            ), action: then)
            switch answer {
            case .allow:
                let again = target(for: then)
                guard again.labels == current.labels, again.appID == current.appID else { return .next }
                do {
                    try await runOne(then)
                    done.append(then)
                } catch InputHalt.yielded {
                    try await yieldAndWait()
                }
            case .deny:
                historyLines.append("user denied: \(description)")
            case .stop:
                return .stop
            case .reply, .secureContinue:
                break
            }
            return .next
        }
        allowsKey = true
        panel?.acceptKeyWindow()
        let answer = try await ask(AskRequest(question: text, detail: "", kind: .reply), action: nil)
        allowsKey = false
        panel?.releaseKeyWindow()
        if case .reply(let reply) = answer {
            historyLines.append("USER REPLY: \(reply)")
        }
        if answer == .stop { return .stop }
        return .next
    }

    private func ask(_ request: AskRequest, action: Action?) async throws -> AskAnswer {
        // 카드가 떠 있는 동안 사용자 마우스 이동은 양보가 아니라 허용 버튼을 누르러 가는 것이다.
        let hadYields = monitor.yieldsEnabled
        monitor.yieldsEnabled = false
        executor.resetYield()
        phase = .asking(request)
        log(.ask, text: request.question, actions: action.map { [$0] } ?? [])
        let answer: AskAnswer
        if let autoAnswer {
            answer = autoAnswer()
        } else {
            answer = await waitForAsk()
        }
        monitor.yieldsEnabled = hadYields
        try Task.checkCancellation()
        if answer == .stop {
            phase = .ended(ok: false, message: "중지됨")
            return .stop
        }
        log(.answer, text: answerLog(answer), actions: [])
        phase = .thinking
        return answer
    }

    private func runOne(_ action: Action) async throws {
        try await executor.perform(action, from: cursorOrigin())
        performed.append(action)
    }

    private func yieldAndWait() async throws {
        historyLines.append("user took control; remaining actions dropped")
        phase = .yielded
        monitor.yieldsEnabled = false
        try await waitUntilQuiet(1.5, maxWait: 20)
        phase = .thinking
    }

    private func noteUserYield() {
        guard monitor.yieldsEnabled else { return }
        if case .asking = phase { return }
        executor.yield()
        phase = .yielded
        monitor.yieldsEnabled = false
    }

    private func waitUntilQuiet(_ seconds: Double, maxWait: Double = 4) async throws {
        let start = Date()
        while true {
            try Task.checkCancellation()
            // 마우스가 계속 움직이면 조용해지길 기다리다 영영 생각 중에 남는다. 상한 뒤에는 그냥 진행한다.
            if Date().timeIntervalSince(start) >= maxWait { return }
            let elapsed = Date().timeIntervalSince(monitor.lastInput)
            if elapsed >= seconds { return }
            let slice = min(0.1, seconds - elapsed)
            try await Task.sleep(for: .seconds(slice))
        }
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
        try Task.checkCancellation()
        if executor.yielded { throw InputHalt.yielded }
    }

    private func captureTurn() async throws {
        guard let screen = NSScreen.screens.first else { throw ScreenReader.Failure.noDisplay }
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let capture = ScreenReader.Capture(
            displayID: number?.uint32Value ?? CGMainDisplayID(),
            width: Int(screen.frame.width.rounded()),
            height: Int(screen.frame.height.rounded()),
            excludingPID: ProcessInfo.processInfo.processIdentifier
        )
        try await ScreenReader.writeJPEG(capture, to: workURL.appending(path: "screen.jpg"))
        try Task.checkCancellation()
        latestElements = ScreenReader.elements(ownPID: capture.excludingPID)
    }

    private func target(for action: Action) -> ActionTarget {
        let app = NSWorkspace.shared.frontmostApplication
        var role: String?
        var labels: [String] = []
        if let point = point(of: action) {
            if let hit = mock.hit(point) {
                role = hit.role
                if !hit.label.isEmpty { labels = [hit.label] }
            } else if Permissions.accessibilityGranted() {
                let hit = ScreenReader.hit(at: point, ownPID: ProcessInfo.processInfo.processIdentifier)
                role = hit.role
                labels = hit.labels
            }
        }
        return ActionTarget(role: role, labels: labels, appName: app?.localizedName, appID: app?.bundleIdentifier)
    }

    private func verdict(for action: Action, target: ActionTarget) -> SafetyVerdict {
        let pid = ProcessInfo.processInfo.processIdentifier
        let secure = IsSecureEventInputEnabled()
            || (Permissions.accessibilityGranted() && ScreenReader.focusedIsSecure(ownPID: pid))
        let result = combined(action: action, labels: target.labels, appID: target.appID, isSecure: secure, drag: false)
        guard case .drag(_, _, let toX, let toY) = action else { return result }
        let destination = destinationLabels(at: CGPoint(x: toX, y: toY))
        let dragged = combined(action: action, labels: destination, appID: target.appID, isSecure: false, drag: true)
        if dragged == .blockSecure || result == .blockSecure { return .blockSecure }
        if dragged == .confirm || result == .confirm { return .confirm }
        return .allow
    }

    private func combined(
        action: Action,
        labels: [String],
        appID: String?,
        isSecure: Bool,
        drag: Bool
    ) -> SafetyVerdict {
        let values: [String?] = labels.isEmpty ? [nil] : labels
        var result = SafetyVerdict.allow
        for label in values {
            let verdict = SafetyGuard.verdict(
                action: action,
                label: label,
                appID: appID,
                isSecure: isSecure,
                labelIsDragDestination: drag
            )
            if verdict == .blockSecure { return .blockSecure }
            if verdict == .confirm { result = .confirm }
        }
        return result
    }

    private func destinationLabels(at point: CGPoint) -> [String] {
        if let hit = mock.hit(point) {
            return hit.label.isEmpty ? [] : [hit.label]
        }
        guard Permissions.accessibilityGranted() else { return [] }
        return ScreenReader.hit(at: point, ownPID: ProcessInfo.processInfo.processIdentifier).labels
    }

    private func point(of action: Action) -> CGPoint? {
        switch action {
        case .move(let x, let y), .click(let x, let y), .doubleClick(let x, let y), .rightClick(let x, let y),
             .drag(let x, let y, _, _), .scroll(let x, let y, _, _), .overlay(_, let x, let y, _, _):
            CGPoint(x: x, y: y)
        default:
            nil
        }
    }

    private func cursorOrigin() -> CGPoint {
        if let panel {
            let box = panel.blockedBox()
            return CGPoint(x: box.x + 22, y: box.y + box.height / 2)
        }
        return CGPoint(x: screenBox().width / 2, y: 30)
    }

    private func screenBox() -> ValidationBox {
        let size = NSScreen.screens.first?.frame.size ?? CGSize(width: 1512, height: 982)
        return ValidationBox(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
    }

    private func blockedBox() -> ValidationBox {
        panel?.blockedBox() ?? ValidationBox(x: 0, y: 0, width: 0, height: 0)
    }

    private func historyLine(turn: Int, say: String, actions: [Action]) -> String {
        let did = actions.map { $0.historyText() }.joined(separator: ", ")
        return "T\(turn) say: \(say) | did: \(did) | result: ok"
    }

    private func answerLog(_ answer: AskAnswer) -> String {
        switch answer {
        case .allow: "허용"
        case .deny: "거절"
        case .reply(let text): text
        case .secureContinue: SafetyGuard.secureContinue
        case .stop: "중지됨"
        }
    }

    private func log(_ event: TaskLog.Event, text: String, actions: [Action]) {
        try? taskLog.append(TaskLog.Entry(
            task: activeTask,
            driver: driver.rawValue,
            event: event,
            text: text,
            actions: actions
        ))
    }

    private func prepareWork() {
        do {
            try FileManager.default.createDirectory(at: workURL, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: workURL.path)
        } catch {}
        emptyWork()
    }

    private func emptyWork() {
        let manager = FileManager.default
        guard let items = try? manager.contentsOfDirectory(at: workURL, includingPropertiesForKeys: nil) else { return }
        for item in items {
            try? manager.removeItem(at: item)
        }
    }

    private func cleanupGrokSessions() {
        guard cleansGrokSessions else { return }
        let path = workURL.path
        Task { await Driver.removeGrokSessions(workPath: path) }
    }

    private func finishGrokCleanup() async {
        guard cleansGrokSessions else { return }
        await Driver.removeGrokSessions(workPath: workURL.path)
    }

    private func installStops() {
        let workspace = NSWorkspace.shared.notificationCenter
        let names = [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ]
        for name in names {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.stop()
                }
            }
            observers.append(token)
        }
        let quit = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.shutdown()
            }
        }
        observers.append(quit)
    }

    private static func liveWorkURL() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "Cloudia/work")
    }
}

private struct ActionTarget {
    var role: String?
    var labels: [String]
    var appName: String?
    var appID: String?

    var label: String? { labels.first }
}
