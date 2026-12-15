import AppKit
import CoreGraphics

enum InputHalt: Error {
    case yielded
}

@MainActor
final class InputExecutor {
    static let marker: Int64 = 0x434C4F55 // CLOU

    var postsEvents: Bool
    let overlay: CursorOverlay
    weak var monitor: UserInputMonitor?
    private let source: CGEventSource?
    private(set) var yielded = false
    private var mouseDown = false
    private var userCursorDetached = false
    private var savedPointer: CGPoint?

    init(postsEvents: Bool, overlay: CursorOverlay) {
        self.postsEvents = postsEvents
        self.overlay = overlay
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.localEventsSuppressionInterval = 0
        source?.userData = Self.marker
        self.source = source
    }

    func resetYield() {
        yielded = false
    }

    func yield() {
        guard !yielded else { return }
        yielded = true
        releaseAll()
        restoreUserCursor()
    }

    func releaseAll() {
        guard mouseDown else { return }
        emit(.leftMouseUp, at: overlay.specPoint, button: .left, clickState: 1)
        mouseDown = false
    }

    func perform(_ action: Action, from origin: CGPoint) async throws {
        switch action {
        case .move(let x, let y):
            let point = CGPoint(x: x, y: y)
            try await aim(point, from: origin)
            try await injecting {
                post(.mouseMoved, at: point, button: .left, clickState: 0)
            }
        case .click(let x, let y):
            try await click(at: CGPoint(x: x, y: y), from: origin, button: .left, kind: .single)
        case .doubleClick(let x, let y):
            try await click(at: CGPoint(x: x, y: y), from: origin, button: .left, kind: .double)
        case .rightClick(let x, let y):
            try await click(at: CGPoint(x: x, y: y), from: origin, button: .right, kind: .right)
        case .drag(let x, let y, let toX, let toY):
            try await drag(from: CGPoint(x: x, y: y), to: CGPoint(x: toX, y: toY), origin: origin)
        case .scroll(let x, let y, let dx, let dy):
            try await scroll(at: CGPoint(x: x, y: y), dx: dx, dy: dy, from: origin)
        case .type(let text):
            overlay.setTyping(true)
            try await type(text)
            overlay.setTyping(false)
        case .key(let combo):
            try await key(combo)
        case .wait(let ms):
            try await pause(Double(ms) / 1000)
        case .overlay(let text, let x, let y, let w, let h):
            overlay.showNote(text: text, x: x, y: y, w: w, h: h)
        case .ask, .done, .fail:
            break
        }
    }

    private func click(at point: CGPoint, from origin: CGPoint, button: CGMouseButton, kind: ClickKind) async throws {
        try await aim(point, from: origin)
        try await injecting {
            post(.mouseMoved, at: point, button: button, clickState: 0)
            try await pause(0.03)
            let down: CGEventType = button == .right ? .rightMouseDown : .leftMouseDown
            let up: CGEventType = button == .right ? .rightMouseUp : .leftMouseUp
            let states: [Int64] = kind == .double ? [1, 2] : [1]
            for state in states {
                post(down, at: point, button: button, clickState: state)
                mouseDown = true
                try await pause(0.04)
                post(up, at: point, button: button, clickState: state)
                mouseDown = false
            }
            switch kind {
            case .single: overlay.playClick()
            case .double: overlay.playDoubleClick()
            case .right: overlay.playRightClick()
            }
        }
    }

    private func drag(from start: CGPoint, to end: CGPoint, origin: CGPoint) async throws {
        try await aim(start, from: origin)
        try await injecting {
            post(.mouseMoved, at: start, button: .left, clickState: 0)
            try await pause(0.03)
            post(.leftMouseDown, at: start, button: .left, clickState: 1)
            mouseDown = true
            let steps = 20
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                let point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
                overlay.place(at: point)
                post(.leftMouseDragged, at: point, button: .left, clickState: 1)
                try await pause(0.4 / Double(steps))
            }
            post(.leftMouseUp, at: end, button: .left, clickState: 1)
            mouseDown = false
        }
    }

    private func scroll(at point: CGPoint, dx: Double, dy: Double, from origin: CGPoint) async throws {
        try await aim(point, from: origin)
        try await injecting {
            post(.mouseMoved, at: point, button: .left, clickState: 0)
            if canPost {
                let event = CGEvent(
                    scrollWheelEvent2Source: source,
                    units: .pixel,
                    wheelCount: 2,
                    wheel1: Int32(-dy),
                    wheel2: Int32(-dx),
                    wheel3: 0
                )
                event?.location = point
                stamp(event)
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    private func type(_ text: String) async throws {
        for character in text {
            postUnicode(character, down: true)
            postUnicode(character, down: false)
            try await pause(0.008)
        }
    }

    private func key(_ combo: String) async throws {
        guard let parsed = parseKeyCombo(combo), canPost else { return }
        let down = CGEvent(keyboardEventSource: source, virtualKey: parsed.keyCode, keyDown: true)
        down?.flags = parsed.flags
        stamp(down)
        down?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: source, virtualKey: parsed.keyCode, keyDown: false)
        up?.flags = parsed.flags
        stamp(up)
        up?.post(tap: .cghidEventTap)
    }

    private func aim(_ point: CGPoint, from origin: CGPoint) async throws {
        if !overlay.isVisible {
            overlay.show(at: origin)
        }
        await overlay.move(to: point)
        try Task.checkCancellation()
        if yielded { throw InputHalt.yielded }
    }

    /// 클릭은 목표 좌표에 넣되, 화면의 시스템 커서는 제자리에 둔다. 이동은 오버레이 커서가 보여 준다.
    private func injecting(_ work: () async throws -> Void) async throws {
        detachUserCursor()
        do {
            try await work()
            try await pause(0.06)
        } catch {
            restoreUserCursor()
            throw error
        }
        restoreUserCursor()
    }

    private func detachUserCursor() {
        guard postsEvents, source != nil, !yielded, !userCursorDetached else { return }
        savedPointer = CGEvent(source: nil)?.location
        CGAssociateMouseAndMouseCursorPosition(0)
        userCursorDetached = true
    }

    func restoreUserCursor() {
        guard userCursorDetached else { return }
        if let savedPointer {
            monitor?.ignoreMoves(for: 0.08)
            CGWarpMouseCursorPosition(savedPointer)
        }
        CGAssociateMouseAndMouseCursorPosition(1)
        userCursorDetached = false
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
        try Task.checkCancellation()
        if yielded { throw InputHalt.yielded }
    }

    private var canPost: Bool {
        postsEvents && overlay.isVisible && source != nil && !yielded
    }

    private func post(_ type: CGEventType, at point: CGPoint, button: CGMouseButton, clickState: Int64) {
        guard canPost else { return }
        emit(type, at: point, button: button, clickState: clickState)
    }

    private func emit(_ type: CGEventType, at point: CGPoint, button: CGMouseButton, clickState: Int64) {
        guard postsEvents, source != nil else { return }
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        event?.setIntegerValueField(.mouseEventClickState, value: clickState)
        stamp(event)
        event?.post(tap: .cghidEventTap)
    }

    private func postUnicode(_ character: Character, down: Bool) {
        guard canPost else { return }
        let units = Array(String(character).utf16)
        let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
        units.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            event?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
        }
        stamp(event)
        event?.post(tap: .cghidEventTap)
    }

    private func stamp(_ event: CGEvent?) {
        event?.setIntegerValueField(.eventSourceUserData, value: Self.marker)
    }
}

private enum ClickKind {
    case single, double, right
}
