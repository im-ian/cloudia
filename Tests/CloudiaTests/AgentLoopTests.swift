import Foundation
import Testing
@testable import Cloudia

@MainActor
struct AgentLoopTests {
    @Test func mockReachesDoneAfterAllowingSend() async throws {
        let model = try makeModel()
        defer { cleanup(model) }
        var sawAsk = false
        model.autoAnswer = {
            if case .asking(let request) = model.phase, case .decision = request.kind {
                sawAsk = true
            }
            return .allow
        }
        model.taskText = "시험"
        model.driver = .mock
        model.start()
        await model.loopTask?.value
        #expect(sawAsk)
        #expect(model.phase == .idle)
        #expect(model.notice == "시험이 끝났습니다.")
        #expect(model.expanded)
        #expect(sendClicks(model) == 1)
    }

    @Test func denySkipsTheSendClick() async throws {
        let model = try makeModel()
        defer { cleanup(model) }
        model.autoAnswer = { .deny }
        model.taskText = "시험"
        model.driver = .mock
        model.start()
        await model.loopTask?.value
        #expect(model.phase == .idle)
        #expect(model.notice == "시험이 끝났습니다.")
        #expect(sendClicks(model) == 0)
    }

    @Test func stopDropsRemainingActions() async throws {
        let model = try makeModel()
        defer { cleanup(model) }
        model.taskText = "시험"
        model.driver = .mock
        model.start()
        let task = model.loopTask
        try await Task.sleep(for: .milliseconds(300))
        model.stop()
        await task?.value
        #expect(model.phase == .ended(ok: false, message: "중지됨"))
        #expect(model.performed.isEmpty)
    }
}

@MainActor
private func makeModel() throws -> AppModel {
    let id = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: "cloudia-test-\(id)"))
    defaults.removePersistentDomain(forName: "cloudia-test-\(id)")
    let root = FileManager.default.temporaryDirectory.appending(path: "cloudia-test-\(id)", directoryHint: .isDirectory)
    let model = AppModel(
        defaults: defaults,
        workURL: root.appending(path: "work"),
        logURL: root.appending(path: "tasks.log"),
        presentsUI: false,
        postsEvents: false,
        cleansGrokSessions: false
    )
    model.notice = ""
    return model
}

@MainActor
private func cleanup(_ model: AppModel) {
    model.monitor.stop()
    let root = model.workURL.deletingLastPathComponent()
    try? FileManager.default.removeItem(at: root)
}

@MainActor
private func sendClicks(_ model: AppModel) -> Int {
    let point = model.mock.sendPoint
    return model.performed.filter { action in
        guard case .click(let x, let y) = action else { return false }
        return abs(x - point.x) < 1 && abs(y - point.y) < 1
    }.count
}
