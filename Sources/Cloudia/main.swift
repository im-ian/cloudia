import AppKit

@main
struct CloudiaMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let panel = BotPanel(model: AppModel())
        let cursor = CursorOverlay()
        panel.orderFrontRegardless()
        _ = cursor
        app.run()
    }
}
