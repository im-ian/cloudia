import AppKit

@main
struct CloudiaMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = AppModel()
        let panel = BotPanel(model: model)
        panel.orderFrontRegardless()
        model.prepareLaunch()
        app.run()
    }
}
