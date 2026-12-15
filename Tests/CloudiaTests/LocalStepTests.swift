import Testing
@testable import Cloudia

struct LocalStepTests {
    @Test func opensAnAppWithoutAModel() {
        #expect(LocalStep.intent(of: "Safari 열어줘") == .launch("Safari"))
        #expect(LocalStep.intent(of: "사파리 실행해줘") == .launch("사파리"))
        #expect(LocalStep.intent(of: "open Notes") == .launch("Notes"))
        #expect(LocalStep.intent(of: "Safari 열어서 구글 검색해") == nil)
    }

    @Test func clicksOneMatchingLabel() {
        #expect(LocalStep.intent(of: "보내기 눌러") == .click("보내기"))
        #expect(LocalStep.intent(of: "click Reload") == .click("Reload"))
        let elements = [
            ScreenReader.Element(role: "AXButton", label: "보내기", x: 10, y: 20, w: 40, h: 20),
            ScreenReader.Element(role: "AXButton", label: "취소", x: 80, y: 20, w: 40, h: 20),
        ]
        let blocked = ValidationBox(x: 0, y: 0, width: 0, height: 0)
        let point = LocalStep.clickPoint(label: "보내기", elements: elements, blocked: blocked)
        #expect(point?.x == 30)
        #expect(point?.y == 30)
        let two = [
            elements[0],
            ScreenReader.Element(role: "AXButton", label: "보내기", x: 200, y: 20, w: 40, h: 20),
        ]
        #expect(LocalStep.clickPoint(label: "보내기", elements: two, blocked: blocked) == nil)
    }

    @Test func typesAndPressesKeys() {
        #expect(LocalStep.intent(of: "안녕이라고 입력해줘") == .type("안녕"))
        #expect(LocalStep.intent(of: "cmd+c") == .key("cmd+c"))
        #expect(LocalStep.intent(of: "Command+S 눌러") == .key("cmd+s"))
        #expect(LocalStep.intent(of: "시험") == nil)
    }

    @Test func missingAppDoesNotCountAsOpened() async {
        let opened = await LocalStep.openApp("CloudiaDoesNotExistXYZ")
        #expect(!opened)
    }
}
