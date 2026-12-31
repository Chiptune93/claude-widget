import Foundation
import Testing
@testable import AskCore

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [ShellInvocation] = []
    func add(_ value: ShellInvocation) -> Int {
        lock.withLock { values.append(value); return values.count }
    }
    var count: Int { lock.withLock { values.count } }
}

@Suite("전송 전 대상 확인과 실패 중단")
struct AnswerFlowTests {
    private func request(_ fixture: String = "permission-prompt") throws -> (AskRequest, String) {
        let url = try #require(Bundle.module.url(
            forResource: "Fixtures/\(fixture)", withExtension: "txt"))
        let screen = try String(contentsOf: url, encoding: .utf8)
        let prompt = try #require(PromptParse.parse(screen: screen))
        return (AskRequest(backend: .tmux,
                           pane: .init(id: "%1", session: "s", command: "claude", path: "/tmp"),
                           prompt: prompt), screen)
    }

    @Test("화면 변경 시 취소도 보내지 않는다")
    func changedCancel() async throws {
        let (request, screen) = try request()
        let calls = Calls()
        let result = await AnswerFlow.perform(request, action: .cancel) { invocation in
            _ = calls.add(invocation)
            return screen.replacingOccurrences(of: "touch /tmp/scratch-ask-sample-target.txt",
                                                with: "touch /tmp/another-target.txt")
        }
        #expect(result == .changed)
        #expect(calls.count == 1)
    }

    @Test("캡처 실패는 전송 실패이고 키를 보내지 않는다")
    func unreadable() async throws {
        let (request, _) = try request()
        let calls = Calls()
        let result = await AnswerFlow.perform(request, action: .cancel) { invocation in
            _ = calls.add(invocation)
            return nil
        }
        #expect(result == .failed)
        #expect(calls.count == 1)
    }

    @Test("중간 단계 실패 후 후속 Enter를 보내지 않는다")
    func partialFailure() async throws {
        let (request, screen) = try request("question-form")
        let calls = Calls()
        let result = await AnswerFlow.perform(request, action: .select(4, "hello")) { invocation in
            calls.add(invocation) == 1 ? screen : nil
        }
        #expect(result == .failed)
        #expect(calls.count == 2)
    }

    @Test("일반 선택지에 글자 입력을 보내지 않는다")
    func textOnRegularOption() async throws {
        let (request, screen) = try request()
        let calls = Calls()
        let result = await AnswerFlow.perform(request, action: .select(2, "hello")) { invocation in
            _ = calls.add(invocation)
            return screen
        }
        #expect(result == .changed)
        #expect(calls.count == 1)
    }

    @Test("취소된 작업은 화면 확인 이후에도 키를 보내지 않는다")
    func cancelledTask() async throws {
        let (request, screen) = try request()
        let calls = Calls()
        let task = Task {
            await AnswerFlow.perform(request, action: .cancel) { invocation in
                _ = calls.add(invocation)
                return screen
            }
        }
        task.cancel()
        #expect(await task.value == .failed)
        #expect(calls.count == 1)
    }

    @Test("존재하지 않는 선택지는 보내지 않는다")
    func invalidOption() async throws {
        let (request, screen) = try request()
        let calls = Calls()
        let result = await AnswerFlow.perform(request, action: .select(99, nil)) { invocation in
            _ = calls.add(invocation)
            return screen
        }
        #expect(result == .changed)
        #expect(calls.count == 1)
    }
}
