import AppKit

@MainActor
final class MockDriver {
    let window: NSWindow
    private(set) var pressCount = 0
    private(set) var sendCount = 0
    private var nextIndex = 0
    private let presentsWindow: Bool
    private let field = NSTextField(string: "")
    private let countLabel = NSTextField(labelWithString: "0")

    init(presentsWindow: Bool) {
        self.presentsWindow = presentsWindow
        let size = NSSize(width: 360, height: 240)
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "시험"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .visible
        window.backgroundColor = NSColor(srgbRed: 0.09, green: 0.08, blue: 0.07, alpha: 1)
        window.sharingType = .none
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        window.contentView = content
        let press = NSButton(title: "누르기", target: nil, action: nil)
        press.target = self
        press.action = #selector(didPress)
        press.frame = Self.controlFrame(center: CGPoint(x: 60, y: 34), size: CGSize(width: 80, height: 28))
        let send = NSButton(title: "보내기", target: nil, action: nil)
        send.target = self
        send.action = #selector(didSend)
        send.frame = Self.controlFrame(center: CGPoint(x: 60, y: 114), size: CGSize(width: 80, height: 28))
        field.frame = Self.controlFrame(center: CGPoint(x: 180, y: 74), size: CGSize(width: 200, height: 28))
        countLabel.frame = Self.controlFrame(center: CGPoint(x: 180, y: 150), size: CGSize(width: 80, height: 20))
        press.bezelStyle = .rounded
        send.bezelStyle = .rounded
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.placeholderString = "여기"
        countLabel.textColor = NSColor(srgbRed: 0.95, green: 0.93, blue: 0.9, alpha: 1)
        content.addSubview(press)
        content.addSubview(send)
        content.addSubview(field)
        content.addSubview(countLabel)
        placeWindow()
    }

    func present() {
        guard presentsWindow else { return }
        placeWindow()
        window.orderFrontRegardless()
    }

    func dismiss() {
        window.orderOut(nil)
    }

    func resetScript() {
        nextIndex = 0
    }

    func respond() async throws -> String {
        try await Task.sleep(for: .seconds(1))
        try Task.checkCancellation()
        let index = nextIndex
        nextIndex += 1
        return script(index)
    }

    func hit(_ point: CGPoint) -> (role: String, label: String)? {
        if distance(point, pressPoint) <= 44 {
            return ("AXButton", "누르기")
        }
        if distance(point, sendPoint) <= 44 {
            return ("AXButton", "보내기")
        }
        if distance(point, fieldPoint) <= 100 {
            return ("AXTextField", "")
        }
        return nil
    }

    var pressPoint: CGPoint { global(60, 34) }
    var fieldPoint: CGPoint { global(180, 74) }
    var sendPoint: CGPoint { global(60, 114) }
    var dragStart: CGPoint { global(200, 180) }
    var dragEnd: CGPoint { global(300, 200) }

    @objc private func didPress() {
        pressCount += 1
        countLabel.stringValue = String(pressCount)
    }

    @objc private func didSend() {
        sendCount += 1
    }

    private func placeWindow() {
        guard let screen = NSScreen.screens.first else { return }
        let size = window.frame.size
        let origin = NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2)
        window.setFrameOrigin(origin)
    }

    private func global(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        guard let screen = NSScreen.screens.first else {
            return CGPoint(x: (1512 - 360) / 2 + x, y: (982 - 240) / 2 + y)
        }
        let originX = (screen.frame.width - 360) / 2
        let originY = (screen.frame.height - 240) / 2
        return CGPoint(x: originX + x, y: originY + y)
    }

    private func script(_ index: Int) -> String {
        let press = coordinate(pressPoint)
        let field = coordinate(fieldPoint)
        let send = coordinate(sendPoint)
        let start = coordinate(dragStart)
        let end = coordinate(dragEnd)
        switch index {
        case 0:
            return object(say: "누르기를 누릅니다.", actions: [
                #"{"type":"move","x":\#(press.x),"y":\#(press.y)}"#,
                #"{"type":"click","x":\#(press.x),"y":\#(press.y)}"#,
            ])
        case 1:
            return object(say: "글자를 입력합니다.", actions: [
                #"{"type":"click","x":\#(field.x),"y":\#(field.y)}"#,
                #"{"type":"type","text":"안녕 Cloudia"}"#,
            ])
        case 2:
            return object(say: "잠깐 기다립니다.", actions: [
                #"{"type":"overlay","text":"시험 중","x":\#(field.x),"y":\#(field.y)}"#,
                #"{"type":"wait","ms":2000}"#,
            ])
        case 3:
            return object(say: "빈 곳을 움직입니다.", actions: [
                #"{"type":"scroll","x":\#(start.x),"y":\#(start.y),"dx":0,"dy":80}"#,
                #"{"type":"drag","x":\#(start.x),"y":\#(start.y),"toX":\#(end.x),"toY":\#(end.y)}"#,
            ])
        case 4:
            return object(say: "보내기 전 확인합니다.", actions: [
                #"{"type":"ask","text":"보내기를 누를까요?","then":{"type":"click","x":\#(send.x),"y":\#(send.y)}}"#,
            ])
        default:
            return object(say: "끝났습니다.", actions: [
                #"{"type":"done","text":"시험이 끝났습니다."}"#,
            ])
        }
    }

    private func object(say: String, actions: [String]) -> String {
        #"{"say":"\#(say)","actions":[\#(actions.joined(separator: ","))]}"#
    }

    private func coordinate(_ point: CGPoint) -> (x: Int, y: Int) {
        (Int(point.x.rounded()), Int(point.y.rounded()))
    }

    private func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    private static func controlFrame(center: CGPoint, size: CGSize) -> NSRect {
        let height = 240.0
        return NSRect(
            x: center.x - size.width / 2,
            y: height - center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }
}
