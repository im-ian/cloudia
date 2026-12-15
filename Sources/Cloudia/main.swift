import AppKit

@main
struct CloudiaMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        installEditMenu(app)
        let model = AppModel()
        let panel = BotPanel(model: model)
        panel.orderFrontRegardless()
        let tray = StatusTray(model: model)
        tray.install()
        model.prepareLaunch()
        app.run()
    }

    // 메뉴 막대 없는 앱은 편집 메뉴가 없으면 Command+C/V가 전달되지 않는다.
    private static func installEditMenu(_ app: NSApplication) {
        let edit = NSMenu(title: "편집")
        edit.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "잘라내기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "모두 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edit
        let main = NSMenu()
        main.addItem(item)
        app.mainMenu = main
    }
}
