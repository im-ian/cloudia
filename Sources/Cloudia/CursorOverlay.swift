import AppKit
import QuartzCore

@MainActor
final class CursorOverlay {
    private(set) var isVisible = false
    private(set) var specPoint = CGPoint.zero
    private let window: NSWindow
    private let cursorLayer = CALayer()
    private let arrowLayer = CAShapeLayer()
    private let typingLayer = CATextLayer()
    private var notes: [CALayer] = []
    private var callbacks: [AnimationCallback] = []

    init() {
        let frame = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.sharingType = .none
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        window.contentView = view
        self.window = window
        buildCursor()
    }

    var presentsWindow = true

    func place(at spec: CGPoint) {
        place(spec, animated: false)
    }

    func show(at spec: CGPoint) {
        specPoint = spec
        cursorLayer.opacity = 1
        typingLayer.isHidden = true
        place(spec, animated: false)
        isVisible = true
        if presentsWindow {
            window.orderFrontRegardless()
        }
    }

    func move(to spec: CGPoint) async {
        let distance = hypot(spec.x - specPoint.x, spec.y - specPoint.y)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = (reduced || distance < 6) ? 0 : min(max(distance / 1000, 0.32), 1.0)
        guard duration > 0, isVisible, presentsWindow else {
            place(spec, animated: false)
            return
        }
        let target = viewPoint(spec)
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = cursorLayer.presentation()?.position ?? cursorLayer.position
        animation.toValue = target
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        await wait(animation, on: cursorLayer, key: "move")
        place(spec, animated: false)
    }

    func setDimmed(_ dimmed: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursorLayer.opacity = dimmed ? 0.6 : 1
        CATransaction.commit()
    }

    func setTyping(_ typing: Bool) {
        typingLayer.isHidden = !typing
    }

    func playClick() { addRing(dashed: false, delay: 0) }
    func playDoubleClick() {
        addRing(dashed: false, delay: 0)
        addRing(dashed: false, delay: 0.16)
    }
    func playRightClick() { addRing(dashed: true, delay: 0) }

    func showNote(text: String, x: Double, y: Double, w: Double?, h: Double?) {
        guard let root = window.contentView?.layer else { return }
        let holder = CALayer()
        let origin = viewPoint(CGPoint(x: x, y: y))
        if let w, let h {
            let rect = CGRect(x: origin.x, y: origin.y - h, width: w, height: h)
            let border = CAShapeLayer()
            border.frame = rect
            border.path = CGPath(rect: border.bounds, transform: nil)
            border.fillColor = nil
            border.strokeColor = Self.accent
            border.lineWidth = 2
            holder.addSublayer(border)
        }
        let label = Self.makeText(text, size: 13)
        let textSize = min(max(Double(text.count) * 8, 24), 280)
        label.frame = CGRect(x: origin.x + 4, y: origin.y - 22, width: textSize, height: 18)
        let backing = CALayer()
        backing.frame = label.frame.insetBy(dx: -4, dy: -2)
        backing.backgroundColor = Self.accent
        backing.cornerRadius = 4
        holder.addSublayer(backing)
        holder.addSublayer(label)
        root.addSublayer(holder)
        notes.append(holder)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.beginTime = CACurrentMediaTime() + 8
        fade.duration = 0.2
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        let callback = retainCallback { [weak holder] in
            holder?.removeFromSuperlayer()
        }
        fade.delegate = callback
        holder.opacity = 1
        holder.add(fade, forKey: "note")
    }

    func hide() async {
        removeNotes()
        guard isVisible, presentsWindow else {
            isVisible = false
            window.orderOut(nil)
            return
        }
        isVisible = false
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = cursorLayer.presentation()?.opacity ?? cursorLayer.opacity
        fade.toValue = 0
        fade.duration = 0.3
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        await wait(fade, on: cursorLayer, key: "hide")
        cursorLayer.opacity = 0
        window.orderOut(nil)
    }

    private func buildCursor() {
        guard let root = window.contentView?.layer else { return }
        let scale = NSScreen.screens.first?.backingScaleFactor ?? 2
        root.contentsScale = scale
        cursorLayer.bounds = CGRect(x: 0, y: 0, width: 140, height: 48)
        cursorLayer.anchorPoint = CGPoint(x: 2 / 140, y: 46 / 48)
        arrowLayer.frame = cursorLayer.bounds
        arrowLayer.contentsScale = scale
        arrowLayer.path = Self.arrowPath()
        arrowLayer.fillColor = CGColor(gray: 0, alpha: 1)
        arrowLayer.strokeColor = CGColor(gray: 1, alpha: 1)
        arrowLayer.lineWidth = 1.25
        arrowLayer.lineJoin = .miter
        arrowLayer.miterLimit = 8
        arrowLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        arrowLayer.shadowOpacity = 0.28
        arrowLayer.shadowOffset = CGSize(width: 0.4, height: -0.8)
        arrowLayer.shadowRadius = 0.6
        cursorLayer.addSublayer(arrowLayer)
        let tag = CALayer()
        tag.frame = CGRect(x: 22, y: 14, width: 58, height: 16)
        tag.backgroundColor = CGColor(red: 25 / 255, green: 25 / 255, blue: 27 / 255, alpha: 0.94)
        tag.cornerRadius = 8
        tag.shadowColor = CGColor(gray: 0, alpha: 1)
        tag.shadowOpacity = 0.18
        tag.shadowOffset = CGSize(width: 0, height: -0.5)
        tag.shadowRadius = 1
        cursorLayer.addSublayer(tag)
        let name = Self.makeText("Cloudia", size: 11)
        name.foregroundColor = CGColor(red: 240 / 255, green: 240 / 255, blue: 242 / 255, alpha: 1)
        name.frame = CGRect(x: 26, y: 15, width: 52, height: 14)
        cursorLayer.addSublayer(name)
        typingLayer.string = "입력 중"
        typingLayer.fontSize = 11
        typingLayer.foregroundColor = CGColor(red: 240 / 255, green: 240 / 255, blue: 242 / 255, alpha: 1)
        typingLayer.contentsScale = scale
        typingLayer.frame = CGRect(x: 28, y: 8, width: 70, height: 14)
        typingLayer.isHidden = true
        cursorLayer.addSublayer(typingLayer)
        cursorLayer.contentsScale = scale
        root.addSublayer(cursorLayer)
    }

    private func place(_ spec: CGPoint, animated: Bool) {
        specPoint = spec
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        cursorLayer.position = viewPoint(spec)
        CATransaction.commit()
    }

    private func viewPoint(_ spec: CGPoint) -> CGPoint {
        let height = window.contentView?.bounds.height ?? 0
        return CGPoint(x: spec.x, y: height - spec.y)
    }

    private func addRing(dashed: Bool, delay: CFTimeInterval) {
        guard let root = window.contentView?.layer else { return }
        let ring = CAShapeLayer()
        ring.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        ring.path = CGPath(ellipseIn: ring.bounds, transform: nil)
        ring.fillColor = nil
        ring.strokeColor = CGColor(gray: 0, alpha: 0.85)
        ring.lineWidth = 1.25
        if dashed {
            ring.lineDashPattern = [3, 2]
        }
        ring.position = viewPoint(specPoint)
        root.addSublayer(ring)
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.15
        scale.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.35
        group.beginTime = CACurrentMediaTime() + delay
        group.fillMode = .both
        group.isRemovedOnCompletion = false
        let callback = retainCallback { [weak ring] in
            ring?.removeFromSuperlayer()
        }
        group.delegate = callback
        ring.add(group, forKey: "ring")
    }

    private func removeNotes() {
        for note in notes {
            note.removeAllAnimations()
            note.removeFromSuperlayer()
        }
        notes.removeAll()
    }

    private func wait(_ animation: CAAnimation, on layer: CALayer, key: String) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = OnceResume(continuation)
            let callback = retainCallback { once.resume() }
            animation.delegate = callback
            layer.add(animation, forKey: key)
        }
    }

    private func retainCallback(_ body: @escaping @MainActor () -> Void) -> AnimationCallback {
        let callback = AnimationCallback(body)
        callbacks.append(callback)
        return callback
    }

    private static func makeText(_ text: String, size: CGFloat) -> CATextLayer {
        let layer = CATextLayer()
        layer.string = text
        layer.fontSize = size
        layer.foregroundColor = CGColor(gray: 1, alpha: 1)
        layer.contentsScale = NSScreen.screens.first?.backingScaleFactor ?? 2
        layer.alignmentMode = .left
        return layer
    }

    private static let accent = CGColor(red: 1, green: 138 / 255, blue: 61 / 255, alpha: 1)

    private static func arrowPath() -> CGPath {
        // 끝점은 (2, 46). 맥 포인터와 같이 왼쪽 위로 향한 검정 화살이다.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 2, y: 46))
        path.addLine(to: CGPoint(x: 2, y: 29))
        path.addLine(to: CGPoint(x: 6.4, y: 33.2))
        path.addLine(to: CGPoint(x: 10.2, y: 24.6))
        path.addLine(to: CGPoint(x: 12.8, y: 25.8))
        path.addLine(to: CGPoint(x: 9, y: 34.2))
        path.addLine(to: CGPoint(x: 15.4, y: 34.2))
        path.closeSubpath()
        return path
    }
}

private final class OnceResume: @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

private final class AnimationCallback: NSObject, CAAnimationDelegate {
    private let box: CallbackBox

    init(_ body: @escaping @MainActor () -> Void) {
        box = CallbackBox(body)
    }

    nonisolated func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        let box = box
        Task { @MainActor in
            let body = box.body
            box.body = nil
            body?()
        }
    }
}

private final class CallbackBox: @unchecked Sendable {
    var body: (@MainActor () -> Void)?

    init(_ body: @escaping @MainActor () -> Void) {
        self.body = body
    }
}
