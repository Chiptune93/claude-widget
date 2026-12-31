import Foundation
import Testing
@testable import AskCore

/// **여러 개를 고르는 문항**(AskUserQuestion 의 multiSelect).
///
/// 픽스처는 실제로 뜬 화면이다(2026-09-30 · claude 2.1.285). 키 순서도 그 화면에 직접
/// 보내 잰 것이다 — 번호 키는 체크만 토글하고, 커서가 넘어가기 줄에 있으면 먹지 않으며,
/// 번호 여러 개를 한 호출로 보내면 토글이 통째로 사라졌다. 윈도우 판 `multi-select.test.js` 와 같다.
private func screen(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "txt"))
    return try String(contentsOf: url, encoding: .utf8)
}

private func prompt(_ name: String) throws -> PromptParse.Prompt {
    try #require(PromptParse.parse(screen: try screen(name)))
}

private let down4: [Keystroke] = [.down, .down, .down, .down]

private final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [[String]] = []
    func add(_ value: [String]) { lock.withLock { values.append(value) } }
    var all: [[String]] { lock.withLock { values } }
}

@Suite("여러 개를 고르는 문항")
struct MultiSelectTests {
    @Test("체크박스와 넘어가기 줄을 읽는다 — 라벨에는 체크 표시가 남지 않는다")
    func parsesCheckboxes() throws {
        let p = try prompt("multi-select")
        #expect(p.multiSelect == .init(advanceLabel: "Next", cursorOnAdvance: false))
        #expect(p.options.map(\.isChecked) == [false, false, false, false, nil])
        #expect(p.options[0].label.hasPrefix("사과"))
        #expect(p.options[3].label == "Type something")
        #expect(p.options[3].isTextInput)
    }

    @Test("커서가 넘어가기 줄에 있어도 프롬프트다 — 질문이 하나면 그 줄은 Submit")
    func cursorOnAdvance() throws {
        let p = try prompt("multi-select-single-submit")
        #expect(p.multiSelect == .init(advanceLabel: "Submit", cursorOnAdvance: true))
        let anyOptionHasCursor = p.options.contains(where: \.isSelected)
        #expect(!anyOptionHasCursor)
        #expect(p.options.filter { $0.isChecked == true }.map(\.number) == [1, 3])
    }

    @Test("체크해도 제출 단계가 아니고 몇 번째인지 지어내지 않는다")
    func formProgress() throws {
        let checked = try #require(try prompt("multi-select-checked").form)
        #expect(!checked.isSubmitStage)
        #expect(checked.label == "2문항 폼 — 여러 개 고르기")
        let single = try prompt("multi-select-single-submit")
        #expect(single.form?.isSubmitStage == false)
    }

    @Test("터미널에서 체크를 바꿔도 같은 물음이다")
    func sameQuestion() throws {
        let before = try prompt("multi-select")
        let after = try prompt("multi-select-checked")
        #expect(before.isSameQuestion(as: after))
        let other = PromptParse.Prompt(
            title: after.title, question: "다른 질문", body: after.body, options: after.options,
            canCancel: after.canCancel, isNumbered: true, form: after.form, multiSelect: after.multiSelect)
        #expect(!before.isSameQuestion(as: other))
    }

    @Test("달라진 것만 토글하고 넘어가기 줄까지 내려가 Enter")
    func keys() throws {
        let initial = try prompt("multi-select")
        #expect(PromptParse.keystrokes(check: [1, 3], in: initial) == [.digit(1), .digit(3)] + down4 + [.enter])
        #expect(PromptParse.keystrokes(check: [], in: initial) == down4 + [.enter])
        let checked = try prompt("multi-select-checked")
        #expect(PromptParse.keystrokes(check: [1, 3], in: checked) == down4 + [.enter])
        #expect(PromptParse.keystrokes(check: [2], in: checked)
                == [.digit(1), .digit(2), .digit(3)] + down4 + [.enter])
        // 자유 입력은 건드리지 않는다.
        #expect(PromptParse.keystrokes(check: [4], in: initial) == down4 + [.enter])
    }

    @Test("커서가 넘어가기 줄에 있으면 먼저 한 칸 올린다")
    func upFirst() throws {
        let single = try prompt("multi-select-single-submit")
        #expect(PromptParse.keystrokes(check: [2], in: single)
                == [.up, .digit(1), .digit(2), .digit(3), .down, .enter])
    }

    @Test("모르는 자리에서는 키를 만들지 않는다")
    func refuses() throws {
        let initial = try prompt("multi-select")
        let onChat = PromptParse.Prompt(
            title: initial.title, question: initial.question, body: initial.body,
            options: initial.options.map {
                .init(number: $0.number, label: $0.label, isSelected: $0.number == 5, isChecked: $0.isChecked)
            },
            canCancel: true, form: initial.form, multiSelect: initial.multiSelect)
        #expect(PromptParse.keystrokes(check: [1], in: onChat) == nil)
        let form = try prompt("question-form")
        #expect(PromptParse.keystrokes(check: [1], in: form) == nil)
    }

    @Test("번호는 한 단계씩 나눠 보낸다 — 한 호출로 보내면 토글이 사라졌다")
    func steps() {
        let steps = TmuxBackend.sendSteps([.up, .digit(1), .digit(3), .down, .enter], to: "%1")
        #expect(steps.count == 4)
        #expect(TmuxBackend.sendSteps([.digit(2)], to: "%1").count == 1)
    }

    @Test("답하기는 보내기 직전 화면으로 계산해 단계별로 보낸다")
    func flow() async throws {
        let shown = try prompt("multi-select")
        let request = AskRequest(backend: .tmux,
                                 pane: .init(id: "%1", session: "s", command: "claude", path: "/tmp"),
                                 prompt: shown)
        // 카드는 체크 전 화면을 보여 줬지만 그사이 터미널에서 1·3 을 체크했다.
        let fresh = try screen("multi-select-checked")
        let sent = Sent()
        let result = await AnswerFlow.perform(request, action: .check([1])) { invocation in
            if invocation.arguments.contains("send-keys") { sent.add(invocation.arguments) }
            return invocation.arguments.contains("capture-pane") ? fresh : ""
        }
        #expect(result == .sent)
        #expect(sent.all.count == 2)
        #expect(sent.all.first?.last == "3")
        #expect(sent.all.last?.suffix(5) == ["Down", "Down", "Down", "Down", "Enter"])

        // 체크박스가 아닌 번호가 섞이면 보내지 않는다.
        let refused = Sent()
        let changed = await AnswerFlow.perform(request, action: .check([5])) { invocation in
            if invocation.arguments.contains("send-keys") { refused.add(invocation.arguments) }
            return fresh
        }
        #expect(changed == .changed)
        #expect(refused.all.isEmpty)
    }

    @Test("기록에는 번호만 남긴다")
    func history() {
        #expect(ActivityEntry.recordedChoice(checked: [3, 1]) == "선택지 1, 3")
        #expect(ActivityEntry.recordedChoice(checked: []) == "선택 없음")
    }
}
