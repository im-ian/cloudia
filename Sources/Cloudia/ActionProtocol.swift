import Carbon.HIToolbox
import CoreGraphics
import Foundation

struct Turn: Equatable, Sendable {
    var say: String
    var actions: [Action]
}

enum Action: Equatable, Sendable {
    case move(x: Double, y: Double)
    case click(x: Double, y: Double)
    case doubleClick(x: Double, y: Double)
    case rightClick(x: Double, y: Double)
    case drag(x: Double, y: Double, toX: Double, toY: Double)
    case scroll(x: Double, y: Double, dx: Double, dy: Double)
    case type(text: String)
    case key(combo: String)
    case wait(ms: Int)
    case overlay(text: String, x: Double, y: Double, w: Double?, h: Double?)
    indirect case ask(text: String, then: Action?)
    case done(text: String)
    case fail(text: String)

    var isTerminal: Bool {
        switch self {
        case .ask, .done, .fail:
            true
        default:
            false
        }
    }
}

struct KeyCombo: Equatable, Sendable {
    var keyCode: CGKeyCode
    var flags: CGEventFlags
    var key: String
}

struct ValidationBox: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    func contains(_ px: Double, _ py: Double) -> Bool {
        px >= x && py >= y && px < x + width && py < y + height
    }
}

struct ValidationContext: Equatable, Sendable {
    var screen: ValidationBox
    var blocked: ValidationBox
}

enum ParseOutcome: Equatable {
    case success(Turn)
    case failure(String)
}

func parseTurn(from text: String, context: ValidationContext) -> ParseOutcome {
    var last: Turn?
    var lastError: String?
    for fragment in topLevelJSONObjects(in: text) {
        switch decodeTurn(fragment) {
        case .success(let turn):
            last = turn
            lastError = nil
        case .failure(let reason) where reason != nil:
            lastError = reason
        case .failure:
            break
        }
    }
    guard let last else {
        return .failure(lastError ?? "JSON 객체가 없습니다.")
    }
    if let reason = validate(last, context: context) {
        return .failure(reason)
    }
    return .success(last)
}

func parseKeyCombo(_ raw: String) -> KeyCombo? {
    let parts = raw.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
    guard let keyName = parts.last, keyCodes[keyName] != nil else { return nil }
    var flags: CGEventFlags = []
    var seen = Set<String>()
    for name in parts.dropLast() {
        if !seen.insert(name).inserted { return nil }
        switch name {
        case "cmd":
            flags.insert(.maskCommand)
        case "shift":
            flags.insert(.maskShift)
        case "option":
            flags.insert(.maskAlternate)
        case "control":
            flags.insert(.maskControl)
        default:
            return nil
        }
    }
    guard let keyCode = keyCodes[keyName] else { return nil }
    return KeyCombo(keyCode: keyCode, flags: flags, key: keyName)
}

extension Action {
    func historyText() -> String {
        switch self {
        case .move(let x, let y):
            "move(\(formatNumber(x)),\(formatNumber(y)))"
        case .click(let x, let y):
            "click(\(formatNumber(x)),\(formatNumber(y)))"
        case .doubleClick(let x, let y):
            "doubleClick(\(formatNumber(x)),\(formatNumber(y)))"
        case .rightClick(let x, let y):
            "rightClick(\(formatNumber(x)),\(formatNumber(y)))"
        case .drag(let x, let y, let toX, let toY):
            "drag(\(formatNumber(x)),\(formatNumber(y)),\(formatNumber(toX)),\(formatNumber(toY)))"
        case .scroll(let x, let y, let dx, let dy):
            "scroll(\(formatNumber(x)),\(formatNumber(y)),\(formatNumber(dx)),\(formatNumber(dy)))"
        case .type(let text):
            "type(\(quoted(text)))"
        case .key(let combo):
            "key(\(combo))"
        case .wait(let ms):
            "wait(\(ms))"
        case .overlay(let text, _, _, _, _):
            "overlay(\(quoted(text)))"
        case .ask(let text, _):
            "ask(\(quoted(text)))"
        case .done(let text):
            "done(\(quoted(text)))"
        case .fail(let text):
            "fail(\(quoted(text)))"
        }
    }

    func logText() -> String {
        if case .type(let text) = self {
            return "type(\(text.count)자)"
        }
        return historyText()
    }

    func describe(role: String? = nil, label: String? = nil, app: String? = nil) -> String {
        var parts = [summary]
        if let role, let label, !label.isEmpty {
            parts.append("\(role) \"\(label)\"")
        } else if let label, !label.isEmpty {
            parts.append("\"\(label)\"")
        }
        if let app, !app.isEmpty {
            parts.append(app)
        }
        return parts.joined(separator: " · ")
    }

    private var summary: String {
        switch self {
        case .move(let x, let y):
            "이동 (\(formatNumber(x)), \(formatNumber(y)))"
        case .click(let x, let y):
            "클릭 (\(formatNumber(x)), \(formatNumber(y)))"
        case .doubleClick(let x, let y):
            "더블클릭 (\(formatNumber(x)), \(formatNumber(y)))"
        case .rightClick(let x, let y):
            "오른쪽 클릭 (\(formatNumber(x)), \(formatNumber(y)))"
        case .drag(let x, let y, let toX, let toY):
            "드래그 (\(formatNumber(x)), \(formatNumber(y))) → (\(formatNumber(toX)), \(formatNumber(toY)))"
        case .scroll(let x, let y, let dx, let dy):
            "스크롤 (\(formatNumber(x)), \(formatNumber(y))) dx \(formatNumber(dx)) dy \(formatNumber(dy))"
        case .type(let text):
            "입력 \"\(text)\""
        case .key(let combo):
            "키 \(combo)"
        case .wait(let ms):
            "대기 \(ms)ms"
        case .overlay(let text, _, _, _, _):
            "표시 \"\(text)\""
        case .ask(let text, _):
            text
        case .done(let text):
            text
        case .fail(let text):
            text
        }
    }
}

private func formatNumber(_ value: Double) -> String {
    if value.isFinite, value.rounded() == value, abs(value) <= Double(Int.max) {
        return String(Int(value))
    }
    return String(value)
}

private func quoted(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\\":
            out += "\\\\"
        case "\"":
            out += "\\\""
        default:
            out.unicodeScalars.append(scalar)
        }
    }
    out += "\""
    return out
}

private func topLevelJSONObjects(in text: String) -> [String] {
    var objects: [String] = []
    let chars = Array(text)
    var index = 0
    var depth = 0
    var inString = false
    var escaped = false
    var start = 0
    while index < chars.count {
        let character = chars[index]
        if inString {
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                inString = false
            }
        } else if character == "\"" {
            inString = true
        } else if character == "{" {
            if depth == 0 {
                start = index
            }
            depth += 1
        } else if character == "}", depth > 0 {
            depth -= 1
            if depth == 0 {
                objects.append(String(chars[start...index]))
            }
        }
        index += 1
    }
    return objects
}

private enum DecodeResult {
    case success(Turn)
    case failure(String?)
}

private func decodeTurn(_ fragment: String) -> DecodeResult {
    guard let data = fragment.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
        return .failure(nil)
    }
    guard object["say"] != nil || object["actions"] != nil else {
        return .failure(nil)
    }
    guard let say = object["say"] as? String, !say.isEmpty else {
        return .failure("say가 없습니다.")
    }
    guard let rawActions = object["actions"] as? [Any] else {
        return .failure("actions가 배열이 아닙니다.")
    }
    var actions: [Action] = []
    for raw in rawActions {
        guard let fields = raw as? [String: Any] else {
            return .failure("액션이 객체가 아닙니다.")
        }
        guard let action = decodeAction(fields) else {
            let type = fields["type"] as? String ?? ""
            if type.isEmpty {
                return .failure("액션 타입이 없습니다.")
            }
            if allowedTypes.contains(type) {
                return .failure("\(type)의 필드가 잘못되었습니다.")
            }
            return .failure("허용하지 않은 타입입니다: \(type)")
        }
        actions.append(action)
    }
    return .success(Turn(say: String(say.prefix(120)), actions: actions))
}

private let allowedTypes: Set<String> = [
    "move", "click", "doubleClick", "rightClick", "drag", "scroll", "type", "key", "wait",
    "overlay", "ask", "done", "fail",
]

private let thenTypes: Set<String> = ["click", "doubleClick", "rightClick", "drag", "type", "key"]

private func decodeAction(_ fields: [String: Any]) -> Action? {
    guard let type = fields["type"] as? String else { return nil }
    switch type {
    case "move":
        guard let x = finiteDouble(fields["x"]), let y = finiteDouble(fields["y"]) else { return nil }
        return .move(x: x, y: y)
    case "click":
        guard let x = finiteDouble(fields["x"]), let y = finiteDouble(fields["y"]) else { return nil }
        return .click(x: x, y: y)
    case "doubleClick":
        guard let x = finiteDouble(fields["x"]), let y = finiteDouble(fields["y"]) else { return nil }
        return .doubleClick(x: x, y: y)
    case "rightClick":
        guard let x = finiteDouble(fields["x"]), let y = finiteDouble(fields["y"]) else { return nil }
        return .rightClick(x: x, y: y)
    case "drag":
        guard let x = finiteDouble(fields["x"]), let y = finiteDouble(fields["y"]),
              let toX = finiteDouble(fields["toX"]), let toY = finiteDouble(fields["toY"])
        else { return nil }
        return .drag(x: x, y: y, toX: toX, toY: toY)
    case "scroll":
        guard let x = finiteDouble(fields["x"]), let y = finiteDouble(fields["y"]),
              let dx = finiteDouble(fields["dx"]), let dy = finiteDouble(fields["dy"])
        else { return nil }
        return .scroll(x: x, y: y, dx: dx, dy: dy)
    case "type":
        guard let text = fields["text"] as? String else { return nil }
        return .type(text: text)
    case "key":
        guard let combo = fields["combo"] as? String else { return nil }
        return .key(combo: combo)
    case "wait":
        guard let ms = integer(fields["ms"]) else { return nil }
        return .wait(ms: ms)
    case "overlay":
        guard let text = fields["text"] as? String,
              let x = finiteDouble(fields["x"]), let y = finiteDouble(fields["y"])
        else { return nil }
        let w = optionalDouble(fields["w"])
        let h = optionalDouble(fields["h"])
        if fields["w"] != nil && w == nil { return nil }
        if fields["h"] != nil && h == nil { return nil }
        return .overlay(text: text, x: x, y: y, w: w, h: h)
    case "ask":
        guard let text = fields["text"] as? String else { return nil }
        if fields["then"] == nil {
            return .ask(text: text, then: nil)
        }
        guard let thenFields = fields["then"] as? [String: Any], let then = decodeAction(thenFields) else {
            return nil
        }
        return .ask(text: text, then: then)
    case "done":
        guard let text = fields["text"] as? String else { return nil }
        return .done(text: text)
    case "fail":
        guard let text = fields["text"] as? String else { return nil }
        return .fail(text: text)
    default:
        return nil
    }
}

private func finiteDouble(_ value: Any?) -> Double? {
    guard let number = value as? NSNumber else { return nil }
    if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
    let numberValue = number.doubleValue
    guard numberValue.isFinite else { return nil }
    return numberValue
}

private func optionalDouble(_ value: Any?) -> Double? {
    guard value != nil else { return nil }
    return finiteDouble(value)
}

private func integer(_ value: Any?) -> Int? {
    guard let number = finiteDouble(value), number.rounded() == number, abs(number) <= Double(Int.max) else {
        return nil
    }
    return Int(number)
}

private func validate(_ turn: Turn, context: ValidationContext) -> String? {
    let count = turn.actions.count
    if count < 1 || count > 5 {
        return "액션은 1개 이상 5개 이하여야 합니다."
    }
    var terminals = 0
    for (index, action) in turn.actions.enumerated() {
        if action.isTerminal {
            terminals += 1
            if index != count - 1 {
                return "ask, done, fail은 마지막에 한 번만 올 수 있습니다."
            }
        }
        if let reason = validateAction(action, context: context, nested: false) {
            return reason
        }
    }
    if terminals > 1 {
        return "ask, done, fail은 마지막에 한 번만 올 수 있습니다."
    }
    return nil
}

private func validateAction(_ action: Action, context: ValidationContext, nested: Bool) -> String? {
    switch action {
    case .move(let x, let y), .click(let x, let y), .doubleClick(let x, let y), .rightClick(let x, let y):
        return validatePoint(x, y, context: context)
    case .drag(let x, let y, let toX, let toY):
        return validatePoint(x, y, context: context) ?? validatePoint(toX, toY, context: context)
    case .scroll(let x, let y, let dx, let dy):
        if let reason = validatePoint(x, y, context: context) { return reason }
        guard dx.isFinite, dy.isFinite, abs(dx) <= 2000, abs(dy) <= 2000 else {
            return "스크롤 거리가 범위를 벗어났습니다."
        }
        return nil
    case .type(let text):
        if text.isEmpty || text.count > 2000 {
            return "입력 글은 1자 이상 2000자 이하여야 합니다."
        }
        if text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return "입력 글에 제어 문자가 있습니다."
        }
        return nil
    case .key(let combo):
        guard parseKeyCombo(combo) != nil else { return "키 조합을 해석할 수 없습니다." }
        return nil
    case .wait(let ms):
        guard (100...5000).contains(ms) else { return "대기 시간이 범위를 벗어났습니다." }
        return nil
    case .overlay(let text, let x, let y, let w, let h):
        if text.isEmpty || text.count > 200 {
            return "오버레이 글은 1자 이상 200자 이하여야 합니다."
        }
        if let reason = validatePoint(x, y, context: context) { return reason }
        if let w, !w.isFinite || w <= 0 { return "오버레이 크기가 잘못되었습니다." }
        if let h, !h.isFinite || h <= 0 { return "오버레이 크기가 잘못되었습니다." }
        return nil
    case .ask(let text, let then):
        if nested { return "ask는 then 안에 올 수 없습니다." }
        if text.isEmpty { return "ask 글이 비어 있습니다." }
        guard let then else { return nil }
        if !isThenAction(then) { return "then에는 클릭, 드래그, 입력, 키만 올 수 있습니다." }
        return validateAction(then, context: context, nested: true)
    case .done(let text), .fail(let text):
        if nested { return "done과 fail은 then 안에 올 수 없습니다." }
        if text.isEmpty { return "결과 글이 비어 있습니다." }
        return nil
    }
}

private func isThenAction(_ action: Action) -> Bool {
    switch action {
    case .click, .doubleClick, .rightClick, .drag, .type, .key:
        true
    default:
        false
    }
}

private func validatePoint(_ x: Double, _ y: Double, context: ValidationContext) -> String? {
    guard x.isFinite, y.isFinite else { return "좌표가 유한한 수가 아닙니다." }
    guard context.screen.contains(x, y) else { return "좌표가 화면 밖입니다." }
    if context.blocked.contains(x, y) { return "좌표가 패널 안입니다." }
    return nil
}

private let keyCodes: [String: CGKeyCode] = {
    var map: [String: CGKeyCode] = [:]
    let named: [(String, Int)] = [
        ("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D),
        ("e", kVK_ANSI_E), ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H),
        ("i", kVK_ANSI_I), ("j", kVK_ANSI_J), ("k", kVK_ANSI_K), ("l", kVK_ANSI_L),
        ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O), ("p", kVK_ANSI_P),
        ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T),
        ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X),
        ("y", kVK_ANSI_Y), ("z", kVK_ANSI_Z),
        ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3),
        ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7),
        ("8", kVK_ANSI_8), ("9", kVK_ANSI_9),
        ("return", kVK_Return), ("tab", kVK_Tab), ("space", kVK_Space), ("escape", kVK_Escape),
        ("delete", kVK_Delete), ("forwarddelete", kVK_ForwardDelete),
        ("up", kVK_UpArrow), ("down", kVK_DownArrow), ("left", kVK_LeftArrow), ("right", kVK_RightArrow),
        ("home", kVK_Home), ("end", kVK_End), ("pageup", kVK_PageUp), ("pagedown", kVK_PageDown),
        ("f1", kVK_F1), ("f2", kVK_F2), ("f3", kVK_F3), ("f4", kVK_F4),
        ("f5", kVK_F5), ("f6", kVK_F6), ("f7", kVK_F7), ("f8", kVK_F8),
        ("f9", kVK_F9), ("f10", kVK_F10), ("f11", kVK_F11), ("f12", kVK_F12),
        ("-", kVK_ANSI_Minus), ("=", kVK_ANSI_Equal),
        ("[", kVK_ANSI_LeftBracket), ("]", kVK_ANSI_RightBracket),
        (";", kVK_ANSI_Semicolon), ("'", kVK_ANSI_Quote),
        (",", kVK_ANSI_Comma), (".", kVK_ANSI_Period), ("/", kVK_ANSI_Slash),
        ("`", kVK_ANSI_Grave),
    ]
    for (name, code) in named {
        map[name] = CGKeyCode(UInt16(code))
    }
    return map
}()
