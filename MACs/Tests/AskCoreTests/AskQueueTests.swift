import Testing
import Foundation
@testable import AskCore

private func request(
    _ pane: String, question: String = "Do you want to proceed?",
    backend: TerminalBackendKind = .tmux
) -> AskRequest {
    AskRequest(
        backend: backend,
        pane: TerminalPane(id: pane, session: "s", command: "claude", path: "/tmp/\(pane)"),
        prompt: PromptParse.Prompt(
            title: "Bash command", question: question, body: "touch x",
            options: [
                .init(number: 1, label: "Yes", isSelected: true),
                .init(number: 2, label: "No", isSelected: false),
            ],
            canCancel: true))
}

@Suite("대기열")
struct AskQueueTests {
    @Test("전송 완료 직전 빈 프레임은 유지하되 새 문항을 덮지 않는다")
    func holdsSendingCardWithoutOverwritingNext() {
        let old = request("%1")
        let next = request("%1", question: "다음 질문")
        var queue = AskQueue()
        queue.observe([old])
        queue.observe([], from: .tmux, holding: [old.id])
        #expect(queue.front == old)
        queue.observe([next], from: .tmux, holding: [old.id])
        #expect(queue.front == next)
    }

    @Test("폼 답변은 확인 중 잠그고 다음 문항으로 교체한다")
    func formTransitionKeepsCardAndOrder() {
        let t = Date(timeIntervalSince1970: 100)
        let original = request("%1")
        let form = AskRequest(backend: original.backend, pane: original.pane,
            prompt: .init(title: "", question: "첫 질문", body: "", options: original.prompt.options,
                canCancel: true, form: FormProgress(line: "←  ☐ 첫째  ☐ 둘째  ✔ Submit  →")))
        var queue = AskQueue()
        queue.observe([form, request("%2")], at: t)
        queue.didSendAnswer(form, at: t)
        #expect(queue.front == form)
        #expect(!queue.containsCurrent(form))
        queue.observe([form, request("%2")], at: t.addingTimeInterval(0.4))
        #expect(!queue.containsCurrent(form))
        let next = request("%1", question: "다음 질문")
        queue.observe([request("%2"), next], at: t.addingTimeInterval(0.6))
        #expect(queue.front == next)
        #expect(queue.containsCurrent(next))
        #expect(queue.items.map(\.pane.id) == ["%1", "%2"])
    }

    @Test("승인과 폼 모두 확인하며 관측 실패에도 잠금은 만료된다")
    func transitionExpires() {
        let t = Date(timeIntervalSince1970: 100)
        let original = request("%1")
        var queue = AskQueue()
        queue.observe([original], at: t)
        queue.didSendAnswer(original, at: t)
        #expect(queue.front == original)
        #expect(queue.isTransitioning(original.id))
        let form = AskRequest(backend: original.backend, pane: original.pane,
            prompt: .init(title: "", question: "질문", body: "", options: original.prompt.options,
                canCancel: true, form: FormProgress(line: "☐ 질문")))
        queue.observe([form], at: t.addingTimeInterval(3))
        queue.didSendAnswer(form, at: t.addingTimeInterval(3))
        queue.expireTransitions(at: t.addingTimeInterval(5))
        #expect(queue.containsCurrent(form))
        queue.observe([], at: t.addingTimeInterval(5))
        #expect(queue.items.isEmpty)
    }

    @Test("최종 제출도 확인하며 이전 질문의 지연된 결과는 다음 질문을 지우지 않는다")
    func submitAndStaleAnswer() {
        let original = request("%1")
        let submit = AskRequest(backend: original.backend, pane: original.pane,
            prompt: .init(title: "", question: "Ready to submit?", body: "", options: original.prompt.options,
                canCancel: false, form: FormProgress(line: "←  ☒ 첫째  ☒ 둘째  ✔ Submit  →")))
        var queue = AskQueue()
        queue.observe([submit])
        queue.didSendAnswer(original)
        #expect(queue.front == submit)
        queue.didSendAnswer(submit)
        #expect(queue.front == submit)
        #expect(queue.isTransitioning(submit.id))
    }

    @Test("전송 후 질문 소멸은 완료이고 같은 질문은 만료 시 복원한다")
    func confirmationAndTimeout() {
        let t = Date(timeIntervalSince1970: 100)
        let old = request("%1")
        var queue = AskQueue()
        queue.observe([old], at: t)
        queue.didSendAnswer(old, at: t)
        #expect(queue.awaitingFreshCapture(since: t.addingTimeInterval(-1)) == [old.id])
        #expect(queue.awaitingFreshCapture(since: t.addingTimeInterval(0.1)).isEmpty)
        queue.observe([old], at: t.addingTimeInterval(0.2))
        #expect(queue.isTransitioning(old.id))
        #expect(queue.expireTransitions(at: t.addingTimeInterval(2)) == [old.id])
        #expect(queue.containsCurrent(old))
        #expect(queue.awaitingFreshCapture(since: t.addingTimeInterval(-1)) == [old.id])
        queue.didSendAnswer(old, at: t.addingTimeInterval(3))
        queue.observe([], at: t.addingTimeInterval(3.2))
        #expect(queue.items.isEmpty)
        #expect(queue.transitionDeadline == nil)
    }

    @Test("먼저 온 것이 앞이다 — 기다린 사람을 뒤로 밀지 않는다")
    func keepsArrivalOrder() {
        var queue = AskQueue()
        queue.observe([request("%1")], at: Date(timeIntervalSince1970: 100))
        queue.observe([request("%1"), request("%2")], at: Date(timeIntervalSince1970: 200))
        #expect(queue.items.map(\.pane.id) == ["%1", "%2"])
        #expect(queue.front?.pane.id == "%1")
        #expect(queue.waitingCount == 1)
    }

    @Test("같은 페인이 다시 보여도 순서는 그대로 — 내용만 갱신한다")
    func updatesInPlace() {
        var queue = AskQueue()
        queue.observe([request("%1"), request("%2")], at: Date(timeIntervalSince1970: 100))
        queue.observe(
            [request("%2", question: "Do you want to continue?")],
            at: Date(timeIntervalSince1970: 200))
        // %1 은 이번 관측에 없다 = 화면에서 사라졌다 = 사용자가 터미널에서 직접 답했다.
        #expect(queue.items.map(\.pane.id) == ["%2"])
        #expect(queue.front?.prompt.question == "Do you want to continue?")
    }

    @Test("답한 건은 즉시 빠진다 — 다음 폴링까지 남아 있으면 두 번 답하게 된다")
    func resolveRemovesImmediately() {
        var queue = AskQueue()
        queue.observe([request("%1"), request("%2")], at: Date(timeIntervalSince1970: 100))
        queue.resolve(id: "tmux:%1")
        #expect(queue.items.map(\.pane.id) == ["%2"])
    }

    @Test("방금 답한 페인은 잠깐 무시한다 — 화면이 아직 옛 프롬프트를 들고 있다")
    func ignoresRecentlyResolved() {
        var queue = AskQueue()
        let t0 = Date(timeIntervalSince1970: 100)
        queue.observe([request("%1")], at: t0)
        queue.resolve(id: "tmux:%1", at: t0)
        // 키를 보낸 직후의 폴링은 아직 프롬프트가 그려진 화면을 본다.
        queue.observe([request("%1")], at: t0.addingTimeInterval(0.5))
        #expect(queue.items.isEmpty)
        // 억제가 풀린 뒤에도 남아 있으면 그건 진짜 새 질문이다.
        queue.observe([request("%1")], at: t0.addingTimeInterval(5))
        #expect(queue.items.count == 1)
    }

    @Test("빈 관측이면 비어 있다")
    func emptyObservation() {
        var queue = AskQueue()
        queue.observe([request("%1")], at: Date())
        queue.observe([], at: Date())
        #expect(queue.items.isEmpty)
        #expect(queue.front == nil)
        #expect(queue.waitingCount == 0)
    }
}

@Suite("터미널이 여럿일 때의 정체성")
struct MultiBackendQueueTests {

    /// 페인 번호는 터미널마다 따로 매겨진다 — tmux 의 `%1` 과 kitty 의 `1` 은 남남이다.
    @Test("같은 번호라도 터미널이 다르면 다른 요청이다")
    func separatesByBackend() {
        var queue = AskQueue()
        queue.observe(
            [request("1", backend: .tmux), request("1", backend: .kitty)],
            at: Date(timeIntervalSince1970: 100))
        #expect(queue.items.count == 2)
        #expect(Set(queue.items.map(\.id)) == ["tmux:1", "kitty:1"])
    }

    @Test("한쪽에 답해도 다른 쪽은 남는다")
    func resolvesOnlyOne() {
        var queue = AskQueue()
        queue.observe(
            [request("1", backend: .tmux), request("1", backend: .kitty)],
            at: Date(timeIntervalSince1970: 100))
        queue.resolve(id: "tmux:1")
        #expect(queue.items.map(\.id) == ["kitty:1"])
    }
}

@Suite("터미널마다 따로 관측한다")
struct PerBackendObserveTests {

    private let t0 = Date(timeIntervalSince1970: 100)

    /// 터미널이 여럿이면 각자 속도가 다르다 — 느린 쪽이 한 바퀴를 5초 잡아먹는 동안
    /// 빠른 쪽까지 멈춰 세우면, 그 터미널의 물음이 그만큼 늦게 뜬다
    /// (실측 2026-09-22: tmux 단독 2.6초 → 느린 백엔드를 더하자 8.9초).
    @Test("한 터미널의 관측은 그 터미널 것만 바꾼다")
    func replacesOnlyOwnSlice() {
        var queue = AskQueue()
        queue.observe([request("1", backend: .tmux)], from: .tmux, at: t0)
        queue.observe([request("9", backend: .kitty)], from: .kitty, at: t0)
        #expect(Set(queue.items.map(\.id)) == ["tmux:1", "kitty:9"])

        // tmux 쪽이 비었다고 해서 kitty 쪽 카드가 사라지면 안 된다.
        queue.observe([], from: .tmux, at: t0.addingTimeInterval(1))
        #expect(queue.items.map(\.id) == ["kitty:9"])
    }

    @Test("먼저 온 순서는 터미널이 달라도 지킨다")
    func keepsArrivalOrderAcrossBackends() {
        var queue = AskQueue()
        queue.observe([request("1", backend: .tmux)], from: .tmux, at: t0)
        queue.observe([request("9", backend: .kitty)], from: .kitty, at: t0.addingTimeInterval(1))
        #expect(queue.front?.id == "tmux:1")
    }

    @Test("답한 건은 그 터미널의 다음 관측에서도 잠시 억제된다")
    func settleWindowIsPerRequest() {
        var queue = AskQueue()
        queue.observe([request("1", backend: .tmux)], from: .tmux, at: t0)
        queue.resolve(id: "tmux:1", at: t0)
        queue.observe([request("1", backend: .tmux)], from: .tmux, at: t0.addingTimeInterval(0.5))
        #expect(queue.items.isEmpty)
    }
}
