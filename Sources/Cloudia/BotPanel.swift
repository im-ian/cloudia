import AppKit
import SwiftUI

@MainActor
final class BotPanel: NSPanel {
    let model: AppModel
    private let hosting: NSHostingView<BotPanelView>
    private var applyingMetrics = false

    init(model: AppModel) {
        self.model = model
        let hosting = ClearHostingView(rootView: BotPanelView(model: model, onMetrics: {}))
        self.hosting = hosting
        let size = NSSize(width: model.metrics.width, height: model.metrics.height)
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        titlebarAppearsTransparent = true
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        sharingType = .none
        let root = PanelRootView(hosting: hosting, panel: self)
        root.wantsLayer = true
        root.layer?.backgroundColor = .clear
        root.layer?.isOpaque = false
        contentView = root
        hosting.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: root.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        hosting.rootView = BotPanelView(model: model, onMetrics: { [weak self] in
            self?.applyMetrics()
        })
        applyMetrics()
        model.attach(self)
    }

    func releaseKeyWindow() {
        orderOut(nil)
        orderFrontRegardless()
    }

    func acceptKeyWindow() {
        NSApp.activate(ignoringOtherApps: true)
        makeKey()
        orderFrontRegardless()
    }

    override var canBecomeKey: Bool { model.allowsKey }

    func applyMetrics() {
        guard !applyingMetrics else { return }
        applyingMetrics = true
        defer { applyingMetrics = false }
        let size = NSSize(width: model.metrics.width, height: model.metrics.height)
        setFrame(Self.frame(anchor: model.anchor, size: size), display: true)
    }

    func snapToNearestAnchor() {
        model.anchor = Self.nearestAnchor(to: frame)
        applyMetrics()
    }

    static func frame(anchor: PanelAnchor, size: NSSize) -> NSRect {
        guard let screen = NSScreen.screens.first else {
            return NSRect(origin: .zero, size: size)
        }
        let visible = screen.visibleFrame
        let x: CGFloat
        switch anchor {
        case .topLeft:
            x = visible.minX + 8
        case .topRight:
            x = visible.maxX - size.width - 8
        case .topCenter:
            x = visible.midX - size.width / 2
        }
        let y = visible.maxY - 8 - size.height
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    static func nearestAnchor(to frame: NSRect) -> PanelAnchor {
        let anchors = PanelAnchor.allCases
        return anchors.min { lhs, rhs in
            abs(self.frame(anchor: lhs, size: frame.size).midX - frame.midX)
                < abs(self.frame(anchor: rhs, size: frame.size).midX - frame.midX)
        } ?? .topCenter
    }

    func blockedBox() -> ValidationBox {
        guard let screen = NSScreen.screens.first else {
            return ValidationBox(x: 0, y: 0, width: frame.width, height: frame.height)
        }
        let x = Double(frame.minX - screen.frame.minX)
        let y = Double(screen.frame.maxY - frame.maxY)
        return ValidationBox(x: x, y: y, width: Double(frame.width), height: Double(frame.height))
    }
}

@MainActor
final class PanelRootView: NSView {
    let hosting: NSHostingView<BotPanelView>
    weak var panel: BotPanel?

    init(hosting: NSHostingView<BotPanelView>, panel: BotPanel) {
        self.hosting = hosting
        self.panel = panel
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if panel?.model.expanded == false {
            return self
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        guard panel?.model.expanded == false, let window else { return }
        let start = NSEvent.mouseLocation
        let original = window.frame
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: 86_400, mode: .eventTracking) { event, stop in
            guard let event else {
                stop.pointee = true
                return
            }
            let now = NSEvent.mouseLocation
            if event.type == .leftMouseDragged {
                var next = original
                next.origin.x += now.x - start.x
                next.origin.y += now.y - start.y
                window.setFrame(next, display: true)
            } else if event.type == .leftMouseUp {
                let distance = hypot(now.x - start.x, now.y - start.y)
                if distance < 4 {
                    window.setFrame(original, display: true)
                    self.panel?.model.expand()
                } else {
                    self.panel?.snapToNearestAnchor()
                }
                stop.pointee = true
            }
        }
    }
}

struct BotPanelView: View {
    @Bindable var model: AppModel
    var onMetrics: () -> Void
    @FocusState private var draftFocused: Bool

    var body: some View {
        let metrics = model.metrics
        content
            .frame(width: metrics.width, height: metrics.height)
            .background { if model.expanded { panelChrome } }
            .clipShape(RoundedRectangle(cornerRadius: model.expanded ? Crew.radius : metrics.width / 2, style: .continuous))
            .shadow(color: .black.opacity(model.expanded ? 0.4 : 0.28), radius: model.expanded ? 18 : 8, y: model.expanded ? 6 : 4)
            .background(Color.clear)
            .onAppear(perform: onMetrics)
            .onChange(of: metrics) { _, _ in onMetrics() }
            .onChange(of: model.expanded) { _, expanded in
                guard expanded else { return }
                model.focusComposer()
                draftFocused = true
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.expanded {
            CloudiaMark()
        } else if model.showsPermissions {
            permissionBody
        } else {
            switch model.phase {
            case .idle, .listening:
                inputBody
            case .thinking, .acting, .yielded:
                runningBody
            case .asking(let request):
                askBody(request)
            case .ended(_, let message):
                resultBody(message)
            }
        }
    }

    private var panelChrome: some View {
        RoundedRectangle(cornerRadius: Crew.radius, style: .continuous)
            .fill(Crew.bg)
            .overlay(
                RoundedRectangle(cornerRadius: Crew.radius, style: .continuous)
                    .strokeBorder(Crew.line, lineWidth: 1)
            )
    }

    private var inputBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.showsIntro {
                Text(AppModel.speedNotice)
                Text(AppModel.privacyNotice)
                Button("확인", action: model.dismissIntro)
                    .buttonStyle(QuietButtonStyle())
            }
            ZStack(alignment: .topLeading) {
                if model.draft.isEmpty {
                    Text("시킬 일을 적으세요")
                        .font(.system(size: 15))
                        .foregroundStyle(Crew.faint)
                        .padding(.top, 8)
                        .padding(.leading, 6)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $model.draft)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(Crew.ink)
                    .frame(maxHeight: .infinity)
                    .focused($draftFocused)
                    .onChange(of: model.draft) { _, text in
                        if text.count > 4000 {
                            model.draft = String(text.prefix(4000))
                        }
                    }
                    .onKeyPress(keys: [.return]) { press in
                        if press.modifiers.contains(.shift) {
                            return .ignored
                        }
                        model.submitDraft()
                        return .handled
                    }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Crew.field))
            HStack(spacing: 8) {
                micButton
                DriverSelect(driver: $model.driver)
                Toggle("자동 허용", isOn: $model.autoApprove)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .foregroundStyle(Crew.muted)
                Spacer(minLength: 0)
                Button("보내기", action: model.submitDraft)
                    .buttonStyle(CrewButtonStyle())
            }
            if !model.notice.isEmpty {
                Text(model.notice)
                    .font(.system(size: 12))
                    .foregroundStyle(Crew.muted)
                    .lineLimit(2)
            } else if !model.voiceAvailable {
                Text(model.voiceNotice)
                    .font(.system(size: 12))
                    .foregroundStyle(Crew.muted)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .foregroundStyle(Crew.ink)
    }

    private var micButton: some View {
        let listening = model.phase == .listening
        return Button(action: {}) {
            Image(systemName: "mic.fill")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 28)
                .foregroundStyle(model.voiceAvailable ? Crew.ink : Crew.faint)
                .background(Circle().fill(listening ? Crew.working : Crew.btn))
        }
        .buttonStyle(.plain)
        .disabled(!model.voiceAvailable)
        .help(model.notice.isEmpty ? model.voiceNotice : model.notice)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in model.voiceDown() }
                .onEnded { _ in model.voiceUp() }
        )
    }

    private var runningBody: some View {
        HStack(spacing: 10) {
            CloudiaMark().frame(width: 28, height: 28)
            Text(model.notice.isEmpty ? model.sayLine : model.notice)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(model.statusLine)
                .lineLimit(1)
                .foregroundStyle(Crew.muted)
            Button("Stop", action: model.stop)
                .buttonStyle(StopButtonStyle())
        }
        .font(.system(size: 13))
        .foregroundStyle(Crew.ink)
        .padding(.horizontal, 12)
    }

    private func askBody(_ request: AskRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.statusLine)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Crew.working)
            Text(request.question)
                .lineLimit(2)
            if !request.detail.isEmpty {
                Text(request.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Crew.muted)
                    .lineLimit(2)
            }
            switch request.kind {
            case .decision:
                HStack {
                    Button("허용", action: model.allow).buttonStyle(CrewButtonStyle())
                    Button("거절", action: model.deny).buttonStyle(QuietButtonStyle())
                    Spacer()
                    Button("Stop", action: model.stop).buttonStyle(StopButtonStyle())
                }
            case .reply:
                TextField("답장", text: $model.replyDraft)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Crew.field))
                    .onSubmit(model.sendReply)
                HStack {
                    Button("답장", action: model.sendReply).buttonStyle(CrewButtonStyle())
                    Spacer()
                    Button("Stop", action: model.stop).buttonStyle(StopButtonStyle())
                }
            case .secure:
                HStack {
                    Button(SafetyGuard.secureContinue, action: model.continueAfterSecure).buttonStyle(CrewButtonStyle())
                    Spacer()
                    Button("Stop", action: model.stop).buttonStyle(StopButtonStyle())
                }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Crew.ink)
        .padding(14)
    }

    private func resultBody(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("새 작업", action: model.newTask)
                .buttonStyle(CrewButtonStyle())
        }
        .font(.system(size: 13))
        .foregroundStyle(Crew.ink)
        .padding(14)
    }

    private var permissionBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            permissionRow(
                title: "화면 보기",
                detail: "작업할 화면을 한 장씩 찍어 선택한 AI CLI에 보여 줍니다. 작업이 끝나면 지웁니다.",
                status: model.screenGranted ? "켜짐" : "꺼짐",
                pane: .screen
            )
            permissionRow(
                title: "클릭과 입력",
                detail: "Cloudia 커서가 대신 누르고 입력합니다. 사용자의 마우스와 Esc도 이 권한으로 알아챕니다.",
                status: model.accessibilityGranted ? "켜짐" : "꺼짐",
                pane: .accessibility
            )
            permissionRow(
                title: "말로 지시하기 (선택)",
                detail: "버튼을 누르고 있는 동안만 듣습니다. 오디오는 이 Mac을 떠나지 않습니다.",
                status: model.voiceAvailable ? "선택" : "사용할 수 없음",
                pane: .microphone
            )
            if !model.notice.isEmpty {
                Text(model.notice)
                    .font(.system(size: 11))
                    .foregroundStyle(Crew.muted)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .foregroundStyle(Crew.ink)
    }

    private func permissionRow(title: String, detail: String, status: String, pane: PrivacyPane) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(status == "꺼짐" || status == "사용할 수 없음" ? Crew.muted : Crew.idle)
                .frame(width: 6, height: 6)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(title) · \(status)").font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(Crew.muted).lineLimit(2)
            }
            Spacer(minLength: 4)
            Button("설정 열기") { model.openSettings(pane) }
                .buttonStyle(QuietButtonStyle())
        }
    }
}

private struct DriverSelect: View {
    @Binding var driver: Driver

    var body: some View {
        Menu {
            Picker("모델", selection: $driver) {
                ForEach(Driver.allCases) { item in
                    Text(item.menuTitle).tag(item)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(driver.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Crew.ink)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Crew.faint)
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Crew.bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Crew.line, lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

private extension Driver {
    var title: String {
        switch self {
        case .grok: "Grok"
        case .claude: "Claude"
        case .codex: "Codex"
        case .mock: "Mock"
        }
    }

    var hint: String {
        switch self {
        case .grok: "grok-4.7"
        case .claude: "fable"
        case .codex: "codex"
        case .mock: "시험"
        }
    }

    var menuTitle: String { "\(title) · \(hint)" }
}

@MainActor
final class ClearHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        clearLayer()
    }

    override func layout() {
        super.layout()
        clearLayer()
    }

    private func clearLayer() {
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = .clear
    }
}

private enum Crew {
    static let bg = Color(red: 25 / 255, green: 25 / 255, blue: 27 / 255)
    static let ink = Color(red: 240 / 255, green: 240 / 255, blue: 242 / 255)
    static let muted = Color(red: 142 / 255, green: 142 / 255, blue: 147 / 255)
    static let faint = Color(red: 120 / 255, green: 120 / 255, blue: 126 / 255)
    static let field = Color(red: 34 / 255, green: 34 / 255, blue: 37 / 255)
    static let line = Color(red: 42 / 255, green: 42 / 255, blue: 45 / 255)
    static let btn = Color(red: 58 / 255, green: 58 / 255, blue: 60 / 255)
    static let orange = Color(red: 1, green: 138 / 255, blue: 61 / 255)
    static let working = Color(red: 10 / 255, green: 132 / 255, blue: 1)
    static let idle = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
    static let radius: CGFloat = 14
}

private struct CrewButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Crew.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(configuration.isPressed ? Crew.line : Crew.btn)
            )
    }
}

private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Crew.ink.opacity(configuration.isPressed ? 0.6 : 0.92))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
    }
}

private struct StopButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Crew.bg)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Crew.ink.opacity(configuration.isPressed ? 0.82 : 1))
            )
    }
}

struct CloudiaMark: View {
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
            let face = CGRect(
                x: origin.x + side * 2 / 64,
                y: origin.y + side * 2 / 64,
                width: side * 60 / 64,
                height: side * 60 / 64
            )
            context.fill(Path(ellipseIn: face), with: .color(Crew.orange))
            let eyeW = side * 6 / 64
            let eyeH = side * 10.5 / 64
            let dx = side * 7.2 / 64
            let cy = origin.y + side * 31 / 64
            for sideSign in [-1.0, 1.0] {
                let eye = CGRect(
                    x: origin.x + side / 2 + sideSign * dx - eyeW / 2,
                    y: cy - eyeH / 2,
                    width: eyeW,
                    height: eyeH
                )
                context.fill(Path(roundedRect: eye, cornerRadius: eyeW / 2), with: .color(.white))
            }
        }
    }
}
