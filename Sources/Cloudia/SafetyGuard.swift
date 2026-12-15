import CoreGraphics
import Foundation

enum SafetyVerdict: Equatable, Sendable {
    case allow
    case confirm
    case blockSecure
}

enum SafetyGuard {
    static let securePrompt = "비밀번호는 직접 입력해 주세요. 다 입력했으면 계속을 눌러 주세요."
    static let secureContinue = "계속"

    static func verdict(
        action: Action,
        label: String?,
        appID: String?,
        isSecure: Bool = false,
        labelIsDragDestination: Bool = false
    ) -> SafetyVerdict {
        if case .type = action, isSecure {
            return .blockSecure
        }
        if isClick(action), appID == systemSettingsID {
            return .confirm
        }
        if let combo = keyCombo(of: action), keyNeedsConfirm(combo, appID: appID) {
            return .confirm
        }
        if isPointer(action), let label, labelNeedsConfirm(label, dragDestination: labelIsDragDestination) {
            return .confirm
        }
        return .allow
    }

    static func redact(_ text: String) -> String {
        var value = text
        value = replacing(#"eyJ[A-Za-z0-9_-]*=*\.[A-Za-z0-9_-]*=*\.[A-Za-z0-9_-]*=*"#, in: value, with: "[가림]")
        value = replacing(#"(?i)(Bearer\s+)(\S+)"#, in: value, with: "$1[가림]")
        value = replacing(
            #"(?<![A-Za-z0-9])(?:github_pat_|xoxb-|xoxp-|ghp_|gho_|ghs_|xai-|sk-|AKIA)[A-Za-z0-9_\-]+"#,
            in: value,
            with: "[가림]"
        )
        value = replacing(
            #"(?i)\b(password|passwd|token|secret)\b(\s*[:=]?\s*)(\S+)"#,
            in: value,
            with: "$1$2[가림]"
        )
        value = replacing(
            #"(비밀번호|암호|토큰|인증번호)(\s*[:=]?\s*)(\S+)"#,
            in: value,
            with: "$1$2[가림]"
        )
        value = replacing(#"\b[0-9a-fA-F]{32,}\b"#, in: value, with: "[가림]")
        value = replacing(#"(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{32,}={0,2}(?![A-Za-z0-9+/=])"#, in: value, with: "[가림]")
        return redactCardNumbers(value)
    }

    private static let systemSettingsID = "com.apple.systempreferences"
    private static let messengers: Set<String> = [
        "com.apple.MobileSMS",
        "com.apple.mail",
        "com.tinyspeck.slackmacgap",
        "com.kakao.KakaoTalkMac",
        "com.hnc.Discord",
        "ru.keepcoder.Telegram",
        "com.microsoft.teams2",
        "com.microsoft.Outlook",
    ]
    private static let terminals: Set<String> = [
        "com.apple.Terminal",
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",
        "io.im-ian.acorn",
        "com.imian.crew",
    ]
    private static let koreanSend = ["보내기", "전송", "게시", "공유"]
    private static let koreanOther = ["삭제", "제거", "지우기", "비우기", "결제", "구매", "주문하기", "구독", "송금", "이체", "설치", "허용"]
    private static let english = [
        "empty trash", "place order", "send", "post", "publish", "share", "submit",
        "delete", "remove", "erase", "discard", "pay", "buy", "purchase", "checkout",
        "subscribe", "transfer", "install", "allow",
    ]

    private static func isClick(_ action: Action) -> Bool {
        switch action {
        case .click, .doubleClick, .rightClick:
            true
        default:
            false
        }
    }

    private static func isPointer(_ action: Action) -> Bool {
        switch action {
        case .click, .doubleClick, .rightClick, .drag:
            true
        default:
            false
        }
    }

    private static func keyCombo(of action: Action) -> KeyCombo? {
        if case .key(let raw) = action {
            return parseKeyCombo(raw)
        }
        return nil
    }

    private static func keyNeedsConfirm(_ combo: KeyCombo, appID: String?) -> Bool {
        if combo.key == "return", combo.flags == .maskCommand {
            return true
        }
        if combo.key == "delete" {
            if combo.flags == .maskCommand
                || combo.flags == [.maskCommand, .maskShift]
                || combo.flags == [.maskCommand, .maskAlternate]
            {
                return true
            }
        }
        if combo.key == "return", combo.flags.isEmpty, let appID {
            return messengers.contains(appID) || terminals.contains(appID)
        }
        return false
    }

    private static func labelNeedsConfirm(_ label: String, dragDestination: Bool) -> Bool {
        let withoutExport = label.replacingOccurrences(of: "내보내기", with: "")
        if koreanSend.contains(where: { withoutExport.contains($0) }) {
            return true
        }
        if koreanOther.contains(where: { label.contains($0) }) {
            return true
        }
        if english.contains(where: { containsPhrase(label, $0) }) {
            return true
        }
        if dragDestination {
            if label.contains("휴지통") || containsPhrase(label, "trash") {
                return true
            }
        }
        return false
    }

    private static func containsPhrase(_ label: String, _ phrase: String) -> Bool {
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: phrase))\\b"
        return label.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    private static func redactCardNumbers(_ text: String) -> String {
        let chars = Array(text)
        var result = ""
        var index = 0
        while index < chars.count {
            if chars[index].isNumber, index == 0 || !chars[index - 1].isNumber {
                if let end = cardEnd(chars, from: index) {
                    result += "[가림]"
                    index = end
                    continue
                }
            }
            result.append(chars[index])
            index += 1
        }
        return result
    }

    private static func cardEnd(_ chars: [Character], from start: Int) -> Int? {
        var index = start
        var digits = 0
        var lastDigit = start
        while index < chars.count {
            if chars[index].isNumber {
                digits += 1
                if digits > 19 { return nil }
                lastDigit = index
                index += 1
                continue
            }
            if chars[index] == " " || chars[index] == "-" {
                let next = index + 1
                if next < chars.count, chars[next].isNumber, digits > 0 {
                    index += 1
                    continue
                }
            }
            break
        }
        guard (13...19).contains(digits) else { return nil }
        return lastDigit + 1
    }
}
