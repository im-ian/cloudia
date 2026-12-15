import AppKit
import SwiftUI

@MainActor
final class BotPanel: NSPanel {
    let model: AppModel
    private let hosting: NSHostingView<BotPanelView>
    private var applyingMetrics = false

    init(model: AppModel) {
        self.model = model
        let hosting = NSHostingView(rootView: BotPanelView(model: model, onMetrics: {}))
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
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        sharingType = .none
        let root = PanelRootView(hosting: hosting, panel: self)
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
        makeKey()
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
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: model.expanded ? 16 : 22, style: .continuous))
            .onAppear(perform: onMetrics)
            .onChange(of: metrics) { _, _ in onMetrics() }
            .onChange(of: model.expanded) { _, expanded in
                if expanded { draftFocused = true }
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

    private var background: some View {
        RoundedRectangle(cornerRadius: model.expanded ? 16 : 22, style: .continuous)
            .fill(model.expanded ? Color.black.opacity(0.82) : Color.clear)
    }

    private var inputBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.showsIntro {
                Text(AppModel.speedNotice)
                Text(AppModel.privacyNotice)
                Button("확인", action: model.dismissIntro)
                    .buttonStyle(.borderless)
                    .foregroundStyle(accent)
            }
            TextEditor(text: $model.draft)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .foregroundStyle(.white)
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
            HStack(spacing: 8) {
                Button(action: {}) {
                    Image(systemName: "mic.fill")
                }
                .disabled(!model.voiceAvailable)
                .foregroundStyle(model.phase == .listening ? Color.red : Color.white.opacity(model.voiceAvailable ? 0.92 : 0.45))
                .help(model.notice.isEmpty ? model.voiceNotice : model.notice)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in model.voiceDown() }
                        .onEnded { _ in model.voiceUp() }
                )
                Picker("드라이버", selection: $model.driver) {
                    ForEach(Driver.allCases) { driver in
                        Text(driver.rawValue).tag(driver)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 96)
                Spacer(minLength: 0)
                Button("보내기", action: model.submitDraft)
                    .buttonStyle(.borderless)
                    .foregroundStyle(accent)
            }
            if !model.voiceAvailable {
                Text(model.voiceNotice)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(2)
            } else if !model.notice.isEmpty {
                Text(model.notice)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(2)
            }
        }
        .padding(10)
        .foregroundStyle(.white)
    }

    private var runningBody: some View {
        HStack(spacing: 8) {
            CloudiaMark().frame(width: 28, height: 28)
            Text(model.notice.isEmpty ? model.sayLine : model.notice)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(model.statusLine)
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.7))
            Button("Stop", action: model.stop)
                .buttonStyle(.borderless)
                .foregroundStyle(accent)
        }
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
    }

    private func askBody(_ request: AskRequest) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.statusLine)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.7))
            Text(request.question)
                .lineLimit(2)
            if !request.detail.isEmpty {
                Text(request.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2)
            }
            switch request.kind {
            case .decision:
                HStack {
                    Button("허용", action: model.allow)
                    Button("거절", action: model.deny)
                    Spacer()
                    Button("Stop", action: model.stop)
                }
            case .reply:
                TextField("답장", text: $model.replyDraft)
                    .textFieldStyle(.plain)
                    .onSubmit(model.sendReply)
                HStack {
                    Button("답장", action: model.sendReply)
                    Spacer()
                    Button("Stop", action: model.stop)
                }
            case .secure:
                HStack {
                    Button(SafetyGuard.secureContinue, action: model.continueAfterSecure)
                    Spacer()
                    Button("Stop", action: model.stop)
                }
            }
        }
        .font(.system(size: 13))
        .buttonStyle(.borderless)
        .foregroundStyle(.white)
        .tint(accent)
        .padding(12)
    }

    private func resultBody(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("새 작업", action: model.newTask)
                .buttonStyle(.borderless)
                .foregroundStyle(accent)
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .padding(12)
    }

    private var permissionBody: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(2)
            }
        }
        .padding(10)
        .foregroundStyle(.white)
    }

    private func permissionRow(title: String, detail: String, status: String, pane: PrivacyPane) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(title) · \(status)").font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.72)).lineLimit(2)
            }
            Spacer(minLength: 4)
            Button("설정 열기") { model.openSettings(pane) }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(accent)
        }
    }

    private var accent: Color {
        Color(red: 124 / 255, green: 92 / 255, blue: 1)
    }
}

struct CloudiaMark: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 124 / 255, green: 92 / 255, blue: 1))
            Image(systemName: "cloud.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
            HStack(spacing: 5) {
                Circle().frame(width: 3.5, height: 3.5)
                Circle().frame(width: 3.5, height: 3.5)
            }
            .foregroundStyle(.black.opacity(0.8))
            .offset(y: -1)
        }
    }
}
