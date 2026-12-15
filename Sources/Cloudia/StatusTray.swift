import AppKit
import Observation

@MainActor
final class StatusTray: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func install() {
        guard let button = item.button else { return }
        button.image = Self.faceImage(pointSize: 18)
        button.imageScaling = .scaleProportionallyDown
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        watch()
        refresh()
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = model.expanded ? "패널 접기" : "패널 열기"
        let toggle = NSMenuItem(title: title, action: #selector(toggleFromMenu), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "종료", action: #selector(quit), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = .command
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func toggleFromMenu() {
        model.togglePanel()
        refresh()
    }

    @objc private func quit() {
        model.shutdown()
        NSApp.terminate(nil)
    }

    private func refresh() {
        item.button?.toolTip = "Cloudia · \(model.statusLine)"
    }

    private func watch() {
        withObservationTracking {
            _ = model.phase
            _ = model.expanded
            _ = model.statusLine
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refresh()
                self?.watch()
            }
        }
    }

    private static func faceImage(pointSize: CGFloat) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: false) { rect in
            let face = rect.insetBy(dx: rect.width * 2 / 64, dy: rect.height * 2 / 64)
            NSColor(srgbRed: 1, green: 138 / 255, blue: 61 / 255, alpha: 1).setFill()
            NSBezierPath(ovalIn: face).fill()
            NSColor.white.setFill()
            let eyeW = rect.width * 6 / 64
            let eyeH = rect.height * 10.5 / 64
            let dx = rect.width * 7.2 / 64
            let cy = rect.height * (1 - 31 / 64)
            for side in [-1.0, 1.0] {
                let eye = NSRect(
                    x: rect.midX + side * dx - eyeW / 2,
                    y: cy - eyeH / 2,
                    width: eyeW,
                    height: eyeH
                )
                NSBezierPath(roundedRect: eye, xRadius: eyeW / 2, yRadius: eyeW / 2).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
