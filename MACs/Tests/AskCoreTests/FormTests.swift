import Testing
import Foundation
@testable import AskCore

@Suite("여러 탭 폼 — 몇 번째인지 보여준다")
struct FormProgressTests {

    /// 실물 탭 바 (2026-09-22):
    /// ```
    /// ←  ☐ 본문 처리  ☐ 3줄 구성  ✔ Submit  →     (아직 둘 다 미답)
    /// ←  ☒ 색상 테마  ☒ 폰트 크기  ✔ Submit  →     (둘 다 답함 → 제출 화면)
    ///  ☐ 위젯 이름                                 (질문 하나면 화살표·Submit 없음)
    /// ```
    @Test("미답·답함·제출 탭을 가른다")
    func parsesTabs() {
        let progress = try! #require(FormProgress(line: "←  ☒ 색상 테마  ☐ 폰트 크기  ✔ Submit  →"))
        #expect(progress.steps.count == 3)
        #expect(progress.steps[0].title == "색상 테마")
        #expect(progress.steps[0].isAnswered)
        #expect(progress.steps[1].isAnswered == false)
        #expect(progress.steps[2].isSubmit)
    }

    @Test("질문 수는 Submit 을 빼고 센다")
    func countsQuestionsOnly() {
        let progress = try! #require(FormProgress(line: "←  ☒ A  ☐ B  ✔ Submit  →"))
        #expect(progress.total == 2)
        #expect(progress.answeredCount == 1)
        #expect(progress.label == "2문항 중 2번째")
    }

    @Test("다 답했으면 제출 단계다")
    func submitStage() {
        let progress = try! #require(FormProgress(line: "←  ☒ A  ☒ B  ✔ Submit  →"))
        #expect(progress.isSubmitStage)
        #expect(progress.label == "제출 — 2문항 답함")
    }

    @Test("질문이 하나면 굳이 «1문항 중 1번째» 라고 하지 않는다")
    func singleQuestionStaysQuiet() {
        let progress = try! #require(FormProgress(line: " ☐ 위젯 이름"))
        #expect(progress.total == 1)
        #expect(progress.label == nil)
    }

    @Test("탭 바가 아닌 줄은 폼이 아니다")
    func rejectsOtherLines() {
        #expect(FormProgress(line: " Bash command") == nil)
        #expect(FormProgress(line: "Do you want to proceed?") == nil)
        #expect(FormProgress(line: "") == nil)
    }

    @Test("실물 화면에서 찾아낸다")
    func findsInScreen() throws {
        for (name, expected) in [("question-form", 2), ("form-submit", 2)] {
            let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "txt")
            let text = try String(contentsOf: try #require(url), encoding: .utf8)
            let progress = try #require(FormProgress(inScreen: text), "\(name)")
            #expect(progress.total == expected, "\(name)")
        }
    }
}

@Suite("자유 입력 선택지")
struct TextInputOptionTests {

    @Test("«Type something.» 은 글자를 받는 자리다")
    func detectsTextOption() throws {
        let url = Bundle.module.url(forResource: "Fixtures/question-form", withExtension: "txt")
        let text = try String(contentsOf: try #require(url), encoding: .utf8)
        let prompt = try #require(PromptParse.parse(screen: text))
        let typed = prompt.options.first { $0.isTextInput }
        #expect(typed?.number == 4)
        #expect(prompt.options[0].isTextInput == false)
    }

    /// 실물 (2026-09-22): 커서를 그 줄에 올리고 글자를 치면 라벨 자리에 바로 들어간다.
    /// **여기 남은 `ClaudeAsk` 는 앱 이름이 아니라 그때 실제로 친 글자다** — 측정 당시의
    /// 화면이라 이름을 바꿨다고 같이 고치면 «측정한 것» 이 아니게 된다.
    /// `❯ 4. ClaudeAsk` — 그래서 **이미 친 뒤에는 자유 입력 자리인지 알 수 없다.**
    /// 그건 문제가 아니다. 카드는 보내고 다시 읽을 뿐이다.
    @Test("이미 글자가 들어간 뒤에는 보통 선택지로 보인다")
    func typedLooksNormal() throws {
        let url = Bundle.module.url(forResource: "Fixtures/form-text-input", withExtension: "txt")
        let text = try String(contentsOf: try #require(url), encoding: .utf8)
        let prompt = try #require(PromptParse.parse(screen: text))
        #expect(prompt.options[3].label == "ClaudeAsk")
        #expect(prompt.options[3].isTextInput == false)
    }

    @Test("글자를 보내는 키 묶음 — 자리로 옮기고, 치고, 확정한다")
    func keystrokesForText() {
        #expect(
            PromptParse.keystrokes(type: "ClaudeAsk", at: 4, from: 1, numbered: true)
                == [.digit(4), .text("ClaudeAsk"), .enter])
        // 번호가 없으면 커서로 옮긴다.
        #expect(
            PromptParse.keystrokes(type: "x", at: 3, from: 1, numbered: false)
                == [.down, .down, .text("x"), .enter])
    }

    @Test("빈 글자는 보내지 않는다 — 실수로 빈 답이 확정된다")
    func rejectsEmpty() {
        #expect(PromptParse.keystrokes(type: "", at: 4, from: 1, numbered: true) == nil)
        #expect(PromptParse.keystrokes(type: "   ", at: 4, from: 1, numbered: true) == nil)
    }
}
