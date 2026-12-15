import AppKit
import ApplicationServices
import CoreGraphics

@MainActor
enum Permissions {
    static func screenGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func accessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    static func requestScreen() {
        CGRequestScreenCaptureAccess()
    }

    static func requestAccessibility() {
        // kAXTrustedCheckOptionPrompt의 값. C 전역이라 Swift 6에서 직접 읽지 않는다.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary)
    }

    static func voiceAvailability() -> (hostName: String, enabled: Bool) {
        guard let id = ProcessInfo.processInfo.environment["__CFBundleIdentifier"], !id.isEmpty else {
            return ("터미널 앱", false)
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            return (id, false)
        }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") {
            name = String(name.dropLast(4))
        }
        let bundle = Bundle(url: url)
        let microphone = bundle?.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        let speech = bundle?.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String
        let enabled = !(microphone ?? "").isEmpty && !(speech ?? "").isEmpty
        return (name, enabled)
    }

    static func screenDenied(host: String) -> String {
        "화면을 볼 수 없어 작업을 시작할 수 없습니다. 설정에서 \(host)를 켠 뒤 \(host)를 다시 시작해 주세요."
    }

    static func accessibilityDenied(host: String) -> String {
        "클릭하거나 입력할 수 없습니다. 설정의 손쉬운 사용(또는 기기 제어 및 데이터 접근)에서 \(host)를 켜 주세요."
    }

    static let microphoneDenied = "마이크를 쓸 수 없습니다. 글로는 계속 지시할 수 있습니다."

    @discardableResult
    static func open(_ pane: PrivacyPane) -> Bool {
        let root = "x-apple.systempreferences:com.apple.preference.security"
        if let specific = URL(string: root + "?" + pane.rawValue), NSWorkspace.shared.open(specific) {
            return true
        }
        if let fallback = URL(string: root) {
            NSWorkspace.shared.open(fallback)
        }
        return false
    }
}
