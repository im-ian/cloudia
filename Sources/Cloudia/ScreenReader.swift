import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum ScreenReader {
    struct Element: Equatable, Sendable {
        var role: String
        var label: String
        var x: Int
        var y: Int
        var w: Int
        var h: Int

        var line: String {
            "\(role) \(Self.quoted(label)) \(x),\(y),\(w),\(h)"
        }

        static func quoted(_ text: String) -> String {
            let clipped = String(text.prefix(60))
            guard let data = try? JSONEncoder().encode(clipped),
                  let raw = String(data: data, encoding: .utf8) else {
                return "\"\""
            }
            return raw
        }
    }

    struct Hit: Equatable, Sendable {
        var role: String?
        var labels: [String]
    }

    struct Capture: Sendable {
        var displayID: CGDirectDisplayID
        var width: Int
        var height: Int
        var excludingPID: pid_t
    }

    enum Failure: Error {
        case noDisplay
        case write
    }

    private static let roles: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton",
        "AXPopUpButton", "AXComboBox", "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXSlider",
    ]

    @MainActor private static var manualPIDs: Set<pid_t> = []

    nonisolated static func writeJPEG(_ capture: Capture, to url: URL) async throws {
        guard capture.width > 0, capture.height > 0 else { throw Failure.noDisplay }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == capture.displayID }) else {
            throw Failure.noDisplay
        }
        let excluded = content.windows.filter { $0.owningApplication?.processID == capture.excludingPID }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let config = SCStreamConfiguration()
        config.width = capture.width
        config.height = capture.height
        config.scalesToFit = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Failure.write
        }
        let props = [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary
        CGImageDestinationAddImage(dest, image, props)
        guard CGImageDestinationFinalize(dest) else { throw Failure.write }
    }

    @MainActor
    static func elements(ownPID: pid_t) -> [Element] {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ownPID else { return [] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        prepare(ax, pid: app.processIdentifier)
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(300))
        var budget = 400
        var seen: Set<ObjectIdentifier> = []
        var found: [Element] = []
        if let window = node(ax, kAXFocusedWindowAttribute) {
            walk(window, deadline: deadline, budget: &budget, seen: &seen, into: &found)
        }
        if let focused = node(ax, kAXFocusedUIElementAttribute) {
            let role = text(focused, kAXRoleAttribute)
            if role == "AXMenu" || role == "AXMenuItem" {
                let root = menuRoot(focused, role: role)
                walk(root, deadline: deadline, budget: &budget, seen: &seen, into: &found)
            }
        }
        if let menuBar = node(ax, kAXMenuBarAttribute) {
            collectMenuBar(menuBar, deadline: deadline, budget: &budget, seen: &seen, into: &found)
        }
        return found
    }

    @MainActor
    static func hit(at point: CGPoint, ownPID: pid_t) -> Hit {
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            return Hit(role: nil, labels: [])
        }
        var looked = 0
        for info in list {
            if looked >= 5 { break }
            guard let pid = ownerPID(info), pid != ownPID, !isWindowServer(info) else { continue }
            guard let bounds = windowBounds(info), bounds.contains(point) else { continue }
            looked += 1
            let ax = AXUIElementCreateApplication(pid)
            prepare(ax, pid: pid)
            var found: AXUIElement?
            guard AXUIElementCopyElementAtPosition(ax, Float(point.x), Float(point.y), &found) == .success,
                  let found else { continue }
            let labels = labels(from: found, parents: 2)
            if labels.isEmpty { continue }
            return Hit(role: text(found, kAXRoleAttribute), labels: labels)
        }
        return Hit(role: nil, labels: [])
    }

    @MainActor
    static func focusedIsSecure(ownPID: pid_t) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ownPID else { return false }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        prepare(ax, pid: app.processIdentifier)
        guard let focused = node(ax, kAXFocusedUIElementAttribute) else { return false }
        return text(focused, kAXSubroleAttribute) == "AXSecureTextField"
    }

    @MainActor
    private static func prepare(_ app: AXUIElement, pid: pid_t) {
        AXUIElementSetMessagingTimeout(app, 0.25)
        if manualPIDs.insert(pid).inserted {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
    }

    @MainActor
    private static func collectMenuBar(
        _ menuBar: AXUIElement,
        deadline: ContinuousClock.Instant,
        budget: inout Int,
        seen: inout Set<ObjectIdentifier>,
        into found: inout [Element]
    ) {
        guard consume(menuBar, seen: &seen, budget: &budget) else { return }
        for item in children(menuBar) {
            guard ContinuousClock.now < deadline, budget > 0, found.count < 80 else { return }
            record(item, into: &found)
            let kids = children(item)
            let open = kids.contains { role in
                let name = text(role, kAXRoleAttribute)
                return name == "AXMenu" || name == "AXMenuItem"
            }
            if open {
                for kid in kids {
                    walk(kid, deadline: deadline, budget: &budget, seen: &seen, into: &found)
                }
            }
        }
    }

    @MainActor
    private static func walk(
        _ element: AXUIElement,
        deadline: ContinuousClock.Instant,
        budget: inout Int,
        seen: inout Set<ObjectIdentifier>,
        into found: inout [Element]
    ) {
        guard ContinuousClock.now < deadline, found.count < 80 else { return }
        guard consume(element, seen: &seen, budget: &budget) else { return }
        record(element, into: &found)
        for child in children(element) {
            guard ContinuousClock.now < deadline, budget > 0, found.count < 80 else { return }
            walk(child, deadline: deadline, budget: &budget, seen: &seen, into: &found)
        }
    }

    @MainActor
    private static func consume(_ element: AXUIElement, seen: inout Set<ObjectIdentifier>, budget: inout Int) -> Bool {
        let id = ObjectIdentifier(element)
        guard seen.insert(id).inserted, budget > 0 else { return false }
        budget -= 1
        return true
    }

    @MainActor
    private static func record(_ element: AXUIElement, into found: inout [Element]) {
        guard found.count < 80, let role = text(element, kAXRoleAttribute), roles.contains(role) else { return }
        guard let label = label(of: element), let rect = frame(of: element) else { return }
        guard rect.width >= 4, rect.height >= 4, centerOnMain(rect) else { return }
        found.append(Element(
            role: role,
            label: label,
            x: Int(rect.origin.x.rounded()),
            y: Int(rect.origin.y.rounded()),
            w: Int(rect.width.rounded()),
            h: Int(rect.height.rounded())
        ))
    }

    @MainActor
    private static func menuRoot(_ element: AXUIElement, role: String?) -> AXUIElement {
        guard role == "AXMenuItem", let parent = node(element, kAXParentAttribute),
              text(parent, kAXRoleAttribute) == "AXMenu" else { return element }
        return parent
    }

    @MainActor
    private static func labels(from element: AXUIElement, parents: Int) -> [String] {
        var result: [String] = []
        var current: AXUIElement? = element
        var left = parents + 1
        while let node = current, left > 0 {
            if let label = label(of: node) { result.append(label) }
            current = self.node(node, kAXParentAttribute)
            left -= 1
        }
        return result
    }

    @MainActor
    private static func label(of element: AXUIElement) -> String? {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute] {
            if let value = text(element, name) { return value }
        }
        return nil
    }

    @MainActor
    private static func centerOnMain(_ rect: CGRect) -> Bool {
        let size = NSScreen.screens.first?.frame.size ?? CGSize(width: 1512, height: 982)
        let cx = rect.midX
        let cy = rect.midY
        return cx >= 0 && cy >= 0 && cx < size.width && cy < size.height
    }

    @MainActor
    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let origin = pointValue(element, kAXPositionAttribute),
              let size = sizeValue(element, kAXSizeAttribute) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    @MainActor
    private static func pointValue(_ element: AXUIElement, _ name: String) -> CGPoint? {
        guard let raw = copy(element, name), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(raw as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    @MainActor
    private static func sizeValue(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let raw = copy(element, name), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(raw as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    @MainActor
    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        guard let raw = copy(element, kAXChildrenAttribute), CFGetTypeID(raw) == CFArrayGetTypeID() else { return [] }
        let array = raw as! NSArray
        var result: [AXUIElement] = []
        for item in array {
            let object = item as AnyObject
            guard CFGetTypeID(object) == AXUIElementGetTypeID() else { continue }
            result.append(object as! AXUIElement)
        }
        return result
    }

    @MainActor
    private static func node(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let raw = copy(element, name), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    @MainActor
    private static func text(_ element: AXUIElement, _ name: String) -> String? {
        guard let value = copy(element, name) as? String, !value.isEmpty else { return nil }
        return value
    }

    @MainActor
    private static func copy(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success else { return nil }
        return raw
    }

    private static func ownerPID(_ info: [String: Any]) -> pid_t? {
        (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
    }

    private static func isWindowServer(_ info: [String: Any]) -> Bool {
        // 전체 화면 커서 창은 라벨이 없다.
        let name = info[kCGWindowOwnerName as String] as? String
        return name == "Window Server" || name == "WindowServer"
    }

    private static func windowBounds(_ info: [String: Any]) -> CGRect? {
        guard let raw = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: raw)
    }
}
