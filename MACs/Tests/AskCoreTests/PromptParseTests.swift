import Testing
import Foundation
@testable import AskCore

/// 픽스처는 **실물이다** — 2026-09-21 에 claude 2.1.278 이 실제로 그린 화면을
/// `tmux capture-pane -p` 로 뜬 것. 손으로 지어낸 모양에 파서를 맞추면
/// 화면이 아니라 상상에 맞춘 것이 된다.
private func fixture(_ name: String) throws -> String {
    let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "txt")
    let path = try #require(url, "픽스처 없음: \(name)")
    return try String(contentsOf: path, encoding: .utf8)
}

@Suite("권한 프롬프트 화면 파싱")
struct PromptParseTests {

    @Test("실제 Bash 승인 프롬프트에서 질문과 선택지를 뽑는다")
    func parsesRealBashPrompt() throws {
        let screen = try fixture("permission-prompt")
        let prompt = try #require(PromptParse.parse(screen: screen))

        #expect(prompt.title == "Bash command")
        #expect(prompt.question == "Do you want to proceed?")
        #expect(prompt.options.count == 4)
        #expect(prompt.options[0].number == 1)
        #expect(prompt.options[0].label == "Yes")
        #expect(prompt.options[0].isSelected)
        #expect(prompt.options[3].label == "No")
        #expect(prompt.options[3].isSelected == false)
        // 2번은 길다 — 잘리지 않아야 한다.
        #expect(prompt.options[1].label.hasPrefix("Yes, and allow access to /tmp"))
        #expect(prompt.canCancel)
    }

    @Test("본문(실행될 명령)이 선택 근거로 함께 나온다")
    func capturesBodyContext() throws {
        let screen = try fixture("permission-prompt")
        let prompt = try #require(PromptParse.parse(screen: screen))
        #expect(prompt.body.contains("touch /tmp/scratch-ask-sample-target.txt"))
        // 안내 문구는 선택에 도움이 안 되므로 본문에서 뺀다.
        #expect(prompt.body.contains("Tip: auto mode") == false)
    }

    @Test("프롬프트가 없는 화면은 nil — 없는 것을 있다고 하지 않는다")
    func returnsNilWithoutPrompt() {
        #expect(PromptParse.parse(screen: "그냥 출력입니다\n$ ls\na b c\n") == nil)
        #expect(PromptParse.parse(screen: "") == nil)
    }

    @Test("선택지 없이 질문만 있으면 프롬프트로 보지 않는다")
    func requiresOptions() {
        #expect(PromptParse.parse(screen: "Do you want to proceed?\n\nEsc to cancel") == nil)
    }
}

@Suite("답을 되돌려 보내는 키")
struct AnswerKeysTests {

    @Test("번호 선택은 그 숫자 한 글자")
    func sendsDigit() {
        #expect(PromptParse.keystroke(forOption: 3) == .digit(3))
    }

    @Test("취소는 Escape — tmux 가 아는 이름으로")
    func sendsEscape() {
        #expect(PromptParse.cancelKeystroke() == .escape)
        #expect(Keystroke.escape.literal == "\u{1B}")
    }

    @Test("10 이상은 한 글자로 못 보낸다")
    func rejectsOutOfRange() {
        #expect(PromptParse.keystroke(forOption: 10) == nil)
        #expect(PromptParse.keystroke(forOption: 0) == nil)
    }

    @Test("9 이하는 숫자 한 글자 — 짧은 길이 있으면 그쪽으로")
    func prefersDigit() {
        #expect(PromptParse.keystrokes(select: 3, from: 1) == [.digit(3)])
        #expect(PromptParse.keystrokes(select: 1, from: 5) == [.digit(1)])
    }

    @Test("10 이상은 커서를 옮겨서 고른다 — 죽은 단추를 남기지 않는다")
    func movesCursorBeyondNine() {
        #expect(PromptParse.keystrokes(select: 12, from: 10) == [.down, .down, .enter])
        #expect(PromptParse.keystrokes(select: 10, from: 12) == [.up, .up, .enter])
        #expect(PromptParse.keystrokes(select: 10, from: 10) == [.enter])
    }

    @Test("말이 안 되는 번호는 거부한다")
    func rejectsNonsense() {
        #expect(PromptParse.keystrokes(select: 0, from: 1) == nil)
        #expect(PromptParse.keystrokes(select: 3, from: 0) == nil)
    }

    @Test("화살표는 바이트로도 보낼 수 있다 — tmux 밖 백엔드용")
    func arrowLiterals() {
        #expect(Keystroke.down.literal == "\u{1B}[B")
        #expect(Keystroke.up.literal == "\u{1B}[A")
        #expect(Keystroke.enter.literal == "\r")
    }
}

@Suite("도구 사용 프롬프트 — 설명서와 판단 근거를 가른다")
struct ToolPromptTests {

    /// 실물이다 (2026-09-21 · 실제로 승인을 기다리고 있던 페인 %30).
    /// Bash 프롬프트와 모양이 달라서, 하나로 맞춘 파서가 여기서 깨지는지 본다.
    private func screen() throws -> String {
        let url = Bundle.module.url(forResource: "Fixtures/mcp-tool-prompt", withExtension: "txt")
        return try String(contentsOf: try #require(url), encoding: .utf8)
    }

    @Test("선택지가 둘뿐인 프롬프트도 그대로 읽는다")
    func parsesTwoOptionPrompt() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.title == "Tool use")
        #expect(prompt.options.map(\.number) == [1, 2])
        #expect(prompt.options[1].label == "No")
    }

    @Test("도구 설명서는 본문에서 뺀다 — 고를 때 읽을 것이 아니다")
    func dropsDocumentation() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        // 무엇을 실행하는지는 남아야 한다.
        #expect(prompt.body.contains("demo-build-svc"))
        // 도구 설명·권한 안내는 판단 근거가 아니다.
        #expect(prompt.body.contains("About the") == false)
        #expect(prompt.body.contains("Ask rule") == false)
        #expect(prompt.body.contains("/permissions") == false)
    }

    @Test("버린 줄 수를 말한다 — 조용히 지우면 «전부 보여준 것» 으로 오해한다")
    func reportsHiddenLines() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.hiddenLineCount > 0)
    }

    @Test("Bash 프롬프트에는 숨길 것이 없다")
    func bashHasNothingHidden() throws {
        let url = Bundle.module.url(forResource: "Fixtures/permission-prompt", withExtension: "txt")
        let text = try String(contentsOf: try #require(url), encoding: .utf8)
        let prompt = try #require(PromptParse.parse(screen: text))
        #expect(prompt.hiddenLineCount == 0)
        #expect(prompt.body.contains("touch /tmp/scratch-ask-sample-target.txt"))
    }
}

@Suite("프롬프트가 아닌 것을 프롬프트로 읽지 않는다")
struct FalsePositiveTests {

    private func fixtureText(_ name: String) throws -> String {
        let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "txt")
        return try String(contentsOf: try #require(url), encoding: .utf8)
    }

    /// 실물이다 — 2026-09-21, 에이전트가 이 페인에 쓴 산문. 「1. … 2. … 3. … 4. …」
    /// 목록을 승인 요청으로 읽어 **사용자가 지울 수 없는 카드가 계속 떴다.**
    @Test("에이전트가 쓴 번호 목록은 프롬프트가 아니다")
    func prose() throws {
        #expect(PromptParse.parse(screen: try fixtureText("false-positive-prose")) == nil)
    }

    @Test("커서(❯)가 없으면 프롬프트가 아니다 — 기다리는 중이 아니라는 뜻이다")
    func requiresSelector() {
        let screen = """
            ────────────────────────────────
             Bash command

             Do you want to proceed?
               1. Yes
               2. No

             Esc to cancel
            """
        #expect(PromptParse.parse(screen: screen) == nil)
    }

    @Test("커서가 있고 바닥글도 구분선도 없으면 프롬프트가 아니다")
    func requiresSecondMarker() {
        let screen = """
            골라 주세요
             ❯ 1. 예
               2. 아니오
            """
        #expect(PromptParse.parse(screen: screen) == nil)
    }

    @Test("두 실물 프롬프트는 그대로 읽힌다 — 조건을 조이다 본업을 잃으면 안 된다")
    func stillParsesRealPrompts() throws {
        #expect(PromptParse.parse(screen: try fixtureText("permission-prompt")) != nil)
        #expect(PromptParse.parse(screen: try fixtureText("mcp-tool-prompt")) != nil)
    }
}

@Suite("파일 쓰기 승인 — 상자 모양이 다르다")
struct WritePromptTests {

    /// 실물이다 (2026-09-21). Bash·MCP 와 달리 상자 **안쪽을 점선(`╌`)으로** 또 나누고,
    /// 헤더와 질문 사이에 빈 줄이 없다. 그래서 질문을 «빈 줄까지 거슬러 올라가 잇는»
    /// 방식이 헤더 전체를 삼켰다 — 판단 근거가 질문 자리로 밀려났다.
    private func screen() throws -> String {
        let url = Bundle.module.url(forResource: "Fixtures/write-permission", withExtension: "txt")
        return try String(contentsOf: try #require(url), encoding: .utf8)
    }

    @Test("질문은 한 줄이다 — 구분선도 미리보기도 섞이지 않는다")
    func questionIsOneLine() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.question == "Do you want to create loop2-write-target.txt?")
        #expect(prompt.question.contains("─") == false)
        #expect(prompt.question.contains("╌") == false)
        #expect(prompt.question.contains("Create file") == false)
    }

    @Test("무엇을 어디에 쓰는지가 본문에 남는다 — 그게 고르는 근거다")
    func bodyKeepsDecisionMaterial() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.title == "Create file")
        #expect(prompt.body.contains("loop2-write-target.txt"))
        #expect(prompt.body.contains("hello"))
        // 점선 구분자는 내용이 아니다.
        #expect(prompt.body.contains("╌") == false)
    }

    @Test("접힌 긴 선택지는 이어 붙는다")
    func wrappedOptionJoins() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.options.map(\.number) == [1, 2, 3])
        #expect(prompt.options[1].label.contains("shift+tab"))
        #expect(prompt.options[2].label == "No")
    }
}

@Suite("화면이 잘렸을 때 — 좁고 낮은 페인")
struct TruncatedPromptTests {

    /// 실물이다 (2026-09-21 · 60×14 페인). 상자 위 테두리와 제목이 화면 밖으로
    /// 밀려 나가고, `Tip:` 줄이 접혀 그 **뒷조각이 첫 줄**로 남았다.
    private func screen() throws -> String {
        let url = Bundle.module.url(forResource: "Fixtures/truncated-narrow", withExtension: "txt")
        return try String(contentsOf: try #require(url), encoding: .utf8)
    }

    @Test("잘렸으면 제목을 지어내지 않는다")
    func doesNotInventTitle() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        // 예전에는 접힌 Tip 조각(«"switch to auto mode" below»)이 제목 자리에 들어갔다.
        #expect(prompt.title.isEmpty)
        #expect(prompt.body.contains("switch to auto mode") == false)
    }

    @Test("잘려도 판단 근거와 선택지는 살아 있다")
    func keepsDecisionMaterial() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.question == "Do you want to proceed?")
        #expect(prompt.body.contains("touch /tmp/loopB-tiny.txt"))
        #expect(prompt.options.map(\.number) == [1, 2, 3, 4])
        #expect(prompt.options[3].label == "No")
        #expect(prompt.canCancel)
    }
}

@Suite("질문 폼 — 승인 상자와 모양이 다르다")
struct QuestionFormTests {

    /// 실물이다 (2026-09-21 · plan 모드에서 뜬 `AskUserQuestion` 폼).
    /// 상자 대신 **탭 바**가 있고, 질문 앞에 `│` 가 붙고, 선택지 **한가운데 구분선**이 있다.
    /// 숫자로 선택되는 것은 실측으로 확인했다(`3` → 3번 선택 후 다음 단계).
    private func screen() throws -> String {
        let url = Bundle.module.url(forResource: "Fixtures/question-form", withExtension: "txt")
        return try String(contentsOf: try #require(url), encoding: .utf8)
    }

    @Test("질문 앞의 거터(│)는 내용이 아니다")
    func stripsGutterFromQuestion() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.question.hasPrefix("│") == false)
        #expect(prompt.question.contains("어디로 보낼까요?"))
    }

    @Test("폼의 탭 바를 제목으로 쓰지 않는다")
    func ignoresFormChrome() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.title.contains("Submit") == false)
        #expect(prompt.title.contains("☐") == false)
    }

    @Test("선택지 한가운데 구분선이 라벨에 붙지 않는다")
    func separatorDoesNotJoinLabel() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        for option in prompt.options {
            #expect(option.label.contains("─") == false, "\(option.number)번에 구분선이 붙었다")
        }
        // 구분선 뒤의 선택지도 읽어야 한다 — 건너뛰되 끊지는 않는다.
        #expect(prompt.options.map(\.number) == [1, 2, 3, 4, 5])
    }
}

@Suite("같은 물음인가 — 답하기 직전의 확인")
struct PromptIdentityTests {

    private func prompt(_ question: String, _ labels: [String], selected: Int = 1) -> PromptParse.Prompt {
        PromptParse.Prompt(
            title: "Bash command", question: question, body: "x",
            options: labels.enumerated().map {
                .init(number: $0.offset + 1, label: $0.element, isSelected: $0.offset + 1 == selected)
            },
            canCancel: true)
    }

    @Test("커서만 옮겨진 것은 같은 물음이다")
    func cursorMoveIsSame() {
        let a = prompt("Do you want to proceed?", ["Yes", "No"], selected: 1)
        let b = prompt("Do you want to proceed?", ["Yes", "No"], selected: 2)
        #expect(a.isSameQuestion(as: b))
    }

    @Test("물음이 바뀌면 다른 물음이다 — 여기에 키를 보내면 안 본 것을 승인한다")
    func differentQuestion() {
        let a = prompt("Do you want to proceed?", ["Yes", "No"])
        let b = prompt("Do you want to create foo.txt?", ["Yes", "No"])
        #expect(a.isSameQuestion(as: b) == false)
    }

    @Test("선택지가 바뀌면 다른 물음이다 — 번호의 뜻이 달라진다")
    func differentOptions() {
        let a = prompt("Do you want to proceed?", ["Yes", "No"])
        let b = prompt("Do you want to proceed?", ["Yes", "Yes, and allow", "No"])
        #expect(a.isSameQuestion(as: b) == false)
    }

    @Test("명령 본문이 바뀌면 다른 승인이다")
    func differentBody() {
        let a = prompt("Do you want to proceed?", ["Yes", "No"])
        let b = PromptParse.Prompt(title: a.title, question: a.question,
            body: "rm important.txt", options: a.options, canCancel: a.canCancel)
        #expect(a.isSameQuestion(as: b) == false)
    }

    @Test("제목이나 선택 방식이 바뀌면 다른 승인이다")
    func differentContext() {
        let a = prompt("Do you want to proceed?", ["Yes", "No"])
        let b = PromptParse.Prompt(title: "Write file", question: a.question,
            body: a.body, options: a.options, canCancel: a.canCancel)
        #expect(a.isSameQuestion(as: b) == false)
    }
}

@Suite("번호 없는 선택지 — 신뢰 확인 창")
struct UnnumberedPromptTests {

    /// 실물이다 (2026-09-22 · 새 폴더에서 claude 를 열었을 때).
    /// **번호가 없다** — `❯ No, exit` / `  Yes, I trust this folder`.
    /// 번호 목록만 찾던 때는 이걸 통째로 놓쳤다. 세션을 열 때마다 막히는 자리인데
    /// 위젯은 아무 말도 하지 않았다.
    private func screen() throws -> String {
        let url = Bundle.module.url(forResource: "Fixtures/trust-dialog", withExtension: "txt")
        return try String(contentsOf: try #require(url), encoding: .utf8)
    }

    @Test("번호가 없어도 선택지로 읽는다")
    func parsesUnnumbered() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.options.count == 2)
        #expect(prompt.options[0].label == "No, exit")
        #expect(prompt.options[0].isSelected)
        #expect(prompt.options[1].label == "Yes, I trust this folder")
        #expect(prompt.canCancel)
    }

    @Test("번호가 없다는 사실을 들고 다닌다 — 답하는 방법이 달라진다")
    func marksAsUnnumbered() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.isNumbered == false)
    }

    @Test("번호 없는 것은 숫자로 못 고른다 — 커서를 옮긴다")
    func selectsByCursor() {
        // 화면에 숫자가 없으므로 `2` 를 눌러도 아무 일이 없거나 글자가 찍힌다.
        #expect(PromptParse.keystrokes(select: 2, from: 1, numbered: false) == [.down, .enter])
        #expect(PromptParse.keystrokes(select: 1, from: 2, numbered: false) == [.up, .enter])
        #expect(PromptParse.keystrokes(select: 1, from: 1, numbered: false) == [.enter])
        // 번호가 있으면 여전히 한 글자가 가장 짧다.
        #expect(PromptParse.keystrokes(select: 2, from: 1, numbered: true) == [.digit(2)])
    }

    @Test("물음도 같이 읽는다")
    func readsQuestion() throws {
        let prompt = try #require(PromptParse.parse(screen: try screen()))
        #expect(prompt.question.contains("trust") || prompt.question.contains("Security guide"))
    }

    @Test("기존 프롬프트들은 여전히 번호 있는 것으로 읽힌다")
    func numberedStillNumbered() throws {
        for name in ["permission-prompt", "mcp-tool-prompt", "write-permission", "question-form"] {
            let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "txt")
            let text = try String(contentsOf: try #require(url), encoding: .utf8)
            let prompt = try #require(PromptParse.parse(screen: text), "\(name) 가 안 읽힌다")
            #expect(prompt.isNumbered, "\(name) 는 번호가 있다")
        }
    }

    @Test("에이전트 산문은 여전히 프롬프트가 아니다 — 입력창도 ❯ 로 시작한다")
    func proseStillRejected() throws {
        let url = Bundle.module.url(forResource: "Fixtures/false-positive-prose", withExtension: "txt")
        let text = try String(contentsOf: try #require(url), encoding: .utf8)
        #expect(PromptParse.parse(screen: text) == nil)
    }
}

@Suite("프롬프트를 «인용한» 화면은 프롬프트가 아니다")
struct QuotedPromptTests {

    /// 실물이다 (2026-09-22). 에이전트가 신뢰 확인 창을 설명하려고 화면을 그대로
    /// 옮겨 적었더니 — 커서 줄 · 형제 줄 · `Esc to cancel` 이 전부 갖춰져 —
    /// **그 인용문이 승인 요청으로 읽혔다.**
    ///
    /// 갈라 준 것은 거리다. 실물은 선택지 뒤 2~3줄 안에 바닥글이 오는데,
    /// 인용문 뒤에는 설명이 계속된다.
    @Test("인용된 신뢰 확인 창을 잡지 않는다")
    func rejectsQuoted() throws {
        let url = Bundle.module.url(
            forResource: "Fixtures/false-positive-quoted", withExtension: "txt")
        let text = try String(contentsOf: try #require(url), encoding: .utf8)
        #expect(PromptParse.parse(screen: text) == nil)
    }

    @Test("진짜 신뢰 확인 창은 그대로 잡는다 — 조이다 본업을 잃으면 안 된다")
    func stillParsesReal() throws {
        let url = Bundle.module.url(forResource: "Fixtures/trust-dialog", withExtension: "txt")
        let text = try String(contentsOf: try #require(url), encoding: .utf8)
        #expect(PromptParse.parse(screen: text) != nil)
    }
}
