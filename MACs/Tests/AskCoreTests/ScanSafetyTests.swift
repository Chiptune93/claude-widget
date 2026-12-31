import Foundation
import Testing
@testable import AskCore

@Suite("스캔 실패와 설정 변경 경합")
struct ScanSafetyTests {
    private func request(_ pane: String) -> AskRequest {
        AskRequest(backend: .tmux,
                   pane: .init(id: pane, session: "s", command: "claude", path: "/tmp"),
                   prompt: .init(title: "t", question: "q", body: "b",
                                 options: [.init(number: 1, label: "Yes", isSelected: true)],
                                 canCancel: true))
    }

    @Test("실패한 페인만 이전 관측을 유지한다")
    func preservesFailedPane() {
        let old = [request("%1"), request("%2")]
        let merged = ScanSafety.merged(previous: old, observed: [],
                                       failedPaneIDs: ["%1"], backend: .tmux)
        #expect(merged.map(\.pane.id) == ["%1"])
    }

    @Test("설정 변경 전 스캔 결과는 폐기한다")
    func rejectsStaleGeneration() {
        var generation = ScanGeneration()
        let inProgress = generation.value
        generation.invalidate()
        #expect(generation.accepts(inProgress, enabled: true) == false)
        #expect(generation.accepts(generation.value, enabled: false) == false)
        #expect(generation.accepts(generation.value, enabled: true))
    }

    @Test("같은 페인 다음 질문에 이전 카드 클릭을 적용하지 않는다")
    func rejectsStaleCard() {
        var queue = AskQueue()
        let old = request("%1")
        queue.observe([old])
        let next = AskRequest(backend: .tmux, pane: old.pane,
            prompt: .init(title: "t", question: "new", body: "new body",
                          options: old.prompt.options, canCancel: true))
        queue.observe([next])
        #expect(queue.containsCurrent(old) == false)
        #expect(queue.containsCurrent(next))
    }
}
