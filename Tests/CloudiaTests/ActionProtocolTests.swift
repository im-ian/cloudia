import Carbon.HIToolbox
import CoreGraphics
import Testing

@testable import Cloudia

struct ActionProtocolTests {
    private let context = ValidationContext(
        screen: ValidationBox(x: 0, y: 0, width: 1512, height: 982),
        blocked: ValidationBox(x: 546, y: 41, width: 420, height: 52)
    )

    @Test func decodesThirteenTypes() {
        expectSuccess(
            """
            {"say":"모두","actions":[
              {"type":"move","x":1,"y":2},
              {"type":"click","x":3,"y":4},
              {"type":"doubleClick","x":5,"y":6},
              {"type":"rightClick","x":7,"y":8},
              {"type":"drag","x":9,"y":10,"toX":11,"toY":12}
            ]}
            """
        ) { turn in
            #expect(turn.actions == [
                .move(x: 1, y: 2),
                .click(x: 3, y: 4),
                .doubleClick(x: 5, y: 6),
                .rightClick(x: 7, y: 8),
                .drag(x: 9, y: 10, toX: 11, toY: 12),
            ])
        }
        expectSuccess(
            """
            {"say":"나머지","extra":true,"actions":[
              {"type":"scroll","x":13,"y":14,"dx":-20,"dy":300,"unused":1},
              {"type":"type","text":"날씨"},
              {"type":"key","combo":"cmd+s"},
              {"type":"wait","ms":1000},
              {"type":"overlay","text":"여기","x":15,"y":16,"w":100,"h":40}
            ]}
            """
        ) { turn in
            #expect(turn.actions == [
                .scroll(x: 13, y: 14, dx: -20, dy: 300),
                .type(text: "날씨"),
                .key(combo: "cmd+s"),
                .wait(ms: 1000),
                .overlay(text: "여기", x: 15, y: 16, w: 100, h: 40),
            ])
        }
        expectSuccess(#"{"say":"질문","actions":[{"type":"ask","text":"보낼까요?","then":{"type":"click","x":8,"y":9}}]}"#) { turn in
            #expect(turn.actions == [.ask(text: "보낼까요?", then: .click(x: 8, y: 9))])
        }
        expectSuccess(#"{"say":"질문","actions":[{"type":"ask","text":"뭐라고 쓸까요?"}]}"#) { turn in
            #expect(turn.actions == [.ask(text: "뭐라고 쓸까요?", then: nil)])
        }
        expectSuccess(#"{"say":"끝","actions":[{"type":"done","text":"마쳤습니다"}]}"#) { turn in
            #expect(turn.actions == [.done(text: "마쳤습니다")])
        }
        expectSuccess(#"{"say":"실패","actions":[{"type":"fail","text":"창이 없습니다"}]}"#) { turn in
            #expect(turn.actions == [.fail(text: "창이 없습니다")])
        }
        expectSuccess(#"{"say":"테두리 없음","actions":[{"type":"overlay","text":"글","x":1,"y":2}]}"#) { turn in
            #expect(turn.actions == [.overlay(text: "글", x: 1, y: 2, w: nil, h: nil)])
        }
    }

    @Test func rejectsUnknownType() {
        expectFailure(#"{"say":"x","actions":[{"type":"hover","x":1,"y":2}]}"#)
    }

    @Test func rejectsEmptyAndSixActions() {
        expectFailure(#"{"say":"x","actions":[]}"#)
        expectFailure(
            """
            {"say":"x","actions":[
              {"type":"wait","ms":100},
              {"type":"wait","ms":100},
              {"type":"wait","ms":100},
              {"type":"wait","ms":100},
              {"type":"wait","ms":100},
              {"type":"wait","ms":100}
            ]}
            """
        )
    }

    @Test func rejectsOutOfScreenAndBlockedPoints() {
        expectFailure(#"{"say":"x","actions":[{"type":"click","x":1512,"y":10}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"click","x":-1,"y":10}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"click","x":10,"y":982}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"click","x":600,"y":50}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"drag","x":10,"y":10,"toX":600,"toY":50}]}"#)
        expectSuccess(#"{"say":"x","actions":[{"type":"click","x":0,"y":0}]}"#) { turn in
            #expect(turn.actions == [.click(x: 0, y: 0)])
        }
        expectSuccess(#"{"say":"x","actions":[{"type":"click","x":1511,"y":981}]}"#) { _ in }
        expectSuccess(#"{"say":"x","actions":[{"type":"click","x":966,"y":41}]}"#) { _ in }
    }

    @Test func rejectsTypeControlCharactersAndRange() {
        expectFailure(#"{"say":"x","actions":[{"type":"type","text":"a\nb"}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"type","text":"a\tb"}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"type","text":""}]}"#)
        let long = String(repeating: "가", count: 2001)
        expectFailure(#"{"say":"x","actions":[{"type":"type","text":"\#(long)"}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"wait","ms":99}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"wait","ms":5001}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"wait","ms":100.5}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"scroll","x":1,"y":1,"dx":2001,"dy":0}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"scroll","x":1,"y":1,"dx":0,"dy":-2001}]}"#)
        expectFailure(#"{"say":"x","actions":[{"type":"click","x":true,"y":1}]}"#)
    }

    @Test func usesLastJSONAndKeepsBraceInsideString() {
        expectSuccess(
            """
            먼저 설명입니다.
            {"say":"first","actions":[{"type":"move","x":1,"y":1}]}
            {"say":"second","actions":[{"type":"click","x":2,"y":3}]}
            """
        ) { turn in
            #expect(turn.say == "second")
            #expect(turn.actions == [.click(x: 2, y: 3)])
        }
        expectSuccess(
            #"설명 {"say":"keep } me","actions":[{"type":"done","text":"a}b"}]}"#
        ) { turn in
            #expect(turn.say == "keep } me")
            #expect(turn.actions == [.done(text: "a}b")])
        }
        expectSuccess(
            #"{"say":"quote","actions":[{"type":"type","text":"a\"}b"}]}"#
        ) { turn in
            #expect(turn.actions == [.type(text: "a\"}b")])
        }
    }

    @Test func rejectsTerminalActionInTheMiddle() {
        expectFailure(
            #"{"say":"x","actions":[{"type":"ask","text":"질문"},{"type":"click","x":1,"y":1}]}"#
        )
        expectFailure(
            #"{"say":"x","actions":[{"type":"done","text":"끝"},{"type":"click","x":1,"y":1}]}"#
        )
        expectFailure(
            #"{"say":"x","actions":[{"type":"click","x":1,"y":1},{"type":"done","text":"끝"},{"type":"fail","text":"실패"}]}"#
        )
        expectFailure(
            #"{"say":"x","actions":[{"type":"ask","text":"질문","then":{"type":"wait","ms":200}}]}"#
        )
        expectSuccess(
            #"{"say":"x","actions":[{"type":"click","x":1,"y":1},{"type":"done","text":"끝"}]}"#
        ) { turn in
            #expect(turn.actions.count == 2)
        }
    }

    @Test func truncatesSayAndIgnoresUnknownFields() {
        let long = String(repeating: "가", count: 150)
        expectSuccess(#"{"say":"\#(long)","actions":[{"type":"wait","ms":100}],"note":"무시"}"#) { turn in
            #expect(turn.say.count == 120)
        }
    }

    @Test func interpretsCombos() {
        let save = parseKeyCombo("cmd+s")
        #expect(save?.keyCode == CGKeyCode(kVK_ANSI_S))
        #expect(save?.flags == .maskCommand)

        let reopen = parseKeyCombo("cmd+shift+t")
        #expect(reopen?.keyCode == CGKeyCode(kVK_ANSI_T))
        #expect(reopen?.flags.contains(.maskCommand) == true)
        #expect(reopen?.flags.contains(.maskShift) == true)
        #expect(reopen?.flags.contains(.maskAlternate) == false)

        #expect(parseKeyCombo("return")?.keyCode == CGKeyCode(kVK_Return))
        #expect(parseKeyCombo("return")?.flags.isEmpty == true)
        #expect(parseKeyCombo("f12")?.keyCode == CGKeyCode(kVK_F12))
        #expect(parseKeyCombo("`")?.keyCode == CGKeyCode(kVK_ANSI_Grave))
        #expect(parseKeyCombo("shift+cmd+a")?.flags == [.maskShift, .maskCommand])
        #expect(parseKeyCombo("CMD+s") == nil)
        #expect(parseKeyCombo("cmd+cmd+a") == nil)
        #expect(parseKeyCombo("cmd+") == nil)
        #expect(parseKeyCombo("f13") == nil)
        expectFailure(#"{"say":"x","actions":[{"type":"key","combo":"cmd+hello"}]}"#)
        expectSuccess(#"{"say":"x","actions":[{"type":"key","combo":"cmd+shift+t"}]}"#) { turn in
            #expect(turn.actions == [.key(combo: "cmd+shift+t")])
        }
    }

    @Test func describesClickForTheCard() {
        let text = Action.click(x: 812, y: 440).describe(role: "AXButton", label: "보내기", app: "Mail")
        #expect(text == "클릭 (812, 440) · AXButton \"보내기\" · Mail")
        #expect(Action.type(text: "날씨").logText() == "type(2자)")
        #expect(Action.type(text: "날씨").historyText() == "type(\"날씨\")")
    }

    private func expectSuccess(_ text: String, _ check: (Turn) -> Void) {
        switch parseTurn(from: text, context: context) {
        case .success(let turn):
            check(turn)
        case .failure(let reason):
            Issue.record("expected success, got \(reason)")
        }
    }

    private func expectFailure(_ text: String) {
        if case .success(let turn) = parseTurn(from: text, context: context) {
            Issue.record("expected failure, got \(turn)")
        }
    }
}
