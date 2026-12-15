import AppKit
import Carbon.HIToolbox

@MainActor
final class UserInputMonitor {
    var onYield: () -> Void = {}
    var onStop: () -> Void = {}
    var yieldsEnabled = false
    private(set) var lastInput = Date.distantPast
    private(set) var discreteAfterCapture = false
    private var ignoreMovesUntil = Date.distantPast
    private var lastEscape: Date?
    private var samples: [(time: Date, point: CGPoint)] = []
    private var monitors: [Any] = []

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .scrollWheel, .keyDown,
        ]
        let handle: @Sendable (NSEvent) -> Void = { event in
            let box = EventBox(event)
            Task { @MainActor in
                UserInputMonitorHub.handle(box.event)
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handle) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            handle(event)
            return event
        }) {
            monitors.append(local)
        }
        UserInputMonitorHub.monitor = self
    }

    func stop() {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors.removeAll()
        if UserInputMonitorHub.monitor === self {
            UserInputMonitorHub.monitor = nil
        }
    }

    func ignoreMoves(for interval: TimeInterval) {
        ignoreMovesUntil = Date().addingTimeInterval(interval)
    }

    func beginCaptureWatch() {
        discreteAfterCapture = false
    }

    func handle(_ event: NSEvent) {
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == InputExecutor.marker {
            return
        }
        if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape) {
            let now = Date()
            if let lastEscape, now.timeIntervalSince(lastEscape) <= 1 {
                self.lastEscape = nil
                onStop()
            } else {
                lastEscape = now
            }
            return
        }
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let now = Date()
            if now < ignoreMovesUntil { return }
            let point = event.cgEvent?.location ?? event.locationInWindow
            noteMove(point, at: now)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown:
            noteDiscrete()
        default:
            break
        }
    }

    private func noteMove(_ point: CGPoint, at now: Date) {
        lastInput = now
        guard yieldsEnabled else { return }
        samples.append((now, point))
        samples.removeAll { now.timeIntervalSince($0.time) > 0.3 }
        var total = 0.0
        for index in samples.indices.dropFirst() {
            let previous = samples[index - 1].point
            let current = samples[index].point
            total += hypot(current.x - previous.x, current.y - previous.y)
        }
        if total >= 8 {
            samples.removeAll()
            onYield()
        }
    }

    private func noteDiscrete() {
        lastInput = Date()
        discreteAfterCapture = true
        if yieldsEnabled {
            onYield()
        }
    }
}

private final class EventBox: @unchecked Sendable {
    let event: NSEvent

    init(_ event: NSEvent) {
        self.event = event
    }
}

@MainActor
private enum UserInputMonitorHub {
    static var monitor: UserInputMonitor?
    static func handle(_ event: NSEvent) {
        monitor?.handle(event)
    }
}
