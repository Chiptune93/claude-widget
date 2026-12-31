import Foundation

/// **화면에서 «지금 묻고 있는 것»을 읽어내는 규칙.**
///
/// claude 는 alternate screen 에서 돌아 스크롤백이 없다 — 지나간 화면은 터미널에도
/// tmux 에도 없다. 그래서 읽을 수 있는 것은 `capture-pane` 이 돌려주는 **지금 보이는
/// 한 화면**뿐이고, 이 타입은 그 한 장에서만 판단한다.
///
/// 픽스처는 지어낸 것이 아니라 실측이다 (2026-09-21 · claude 2.1.278):
///
/// ```
/// ──────────────────────────────────────────
///  Bash command
///  Tip: auto mode handles these prompts for you — …
///
///    │ touch /tmp/… && ls -l /tmp/…
///    Create empty file and list it
///
///  Do you want to proceed?
///  ❯ 1. Yes
///    2. Yes, and allow access to /tmp and touch … commands
///    3. Yes, and switch to auto mode · …
///    4. No
///
///  Esc to cancel · Tab to amend
/// ```
///
/// **없는 것을 있다고 하지 않는 것이 이 파서의 절반이다.** 위젯은 여기서 nil 이
/// 나오면 조용히 넘어간다 — 헛카드를 띄우는 비용이 한 번 놓치는 비용보다 크다.
/// 그래서 «선택지가 1번부터 있을 것» 을 요구한다. 그냥 출력에 섞인 번호 목록이
/// 프롬프트로 오인되는 자리가 거기다.
public enum PromptParse {

    /// 고를 수 있는 선택지 하나.
    public struct Option: Equatable, Identifiable, Sendable {
        /// 화면에 찍힌 번호. 그대로 키로 보낸다.
        public let number: Int
        public let label: String
        /// `❯` 가 붙어 있는가 — 지금 커서가 놓인 자리.
        public let isSelected: Bool

        /// **글자를 받는 자리인가.** claude 의 질문 폼은 마지막쯤에 `Type something.`
        /// 을 두는데, 그걸 고르면 그 줄에 직접 타이핑하게 된다(실측 2026-09-22).
        ///
        /// 이미 글자를 친 뒤에는 라벨이 그 글자로 바뀌어 보통 선택지와 구별되지 않는다.
        /// 그건 문제가 아니다 — 카드는 보내고 다시 읽을 뿐이다.
        ///
        /// 여러 개를 고르는 문항에서는 마침표 없이 `[ ] Type something` 으로 뜬다(실측 2026-09-30).
        public var isTextInput: Bool {
            label == "Type something." || (isChecked != nil && label == "Type something")
        }

        /// **체크박스 선택지면 지금 체크돼 있는가.** 아니면 `nil`.
        ///
        /// 여러 개를 고르는 문항은 선택지 앞에 `[ ]` · `[✔]` 를 그린다(실측 2026-09-30).
        /// 표시는 라벨에서 떼어 여기 둔다 — 라벨에 남기면 체크할 때마다 라벨이 바뀌어
        /// 같은 물음이 다른 물음으로 보인다.
        public let isChecked: Bool?

        public var id: Int { number }

        public init(number: Int, label: String, isSelected: Bool, isChecked: Bool? = nil) {
            self.number = number
            self.label = label
            self.isSelected = isSelected
            self.isChecked = isChecked
        }
    }

    /// **여러 개를 고르는 문항**의 넘어가기 줄.
    ///
    /// ```
    /// ❯ 1. [✔] 사과
    ///   2. [ ] 바나나
    ///   3. [ ] Type something
    ///      Next            ← 질문이 하나뿐이면 "Submit"
    /// ```
    ///
    /// 번호가 없어서 숫자로는 못 간다. 번호 키는 체크를 **토글할 뿐** 넘어가지 않는다 —
    /// 이 줄로 커서를 옮겨 Enter 를 쳐야 다음 문항(또는 제출 검토)으로 간다(실측).
    public struct MultiSelect: Equatable, Sendable {
        /// 화면에 적힌 그대로 — `Next` 또는 `Submit`.
        public let advanceLabel: String
        /// 커서가 이 줄에 있는가. **이때는 번호 키가 먹지 않는다**(실측).
        public let cursorOnAdvance: Bool

        public init(advanceLabel: String, cursorOnAdvance: Bool) {
            self.advanceLabel = advanceLabel
            self.cursorOnAdvance = cursorOnAdvance
        }
    }

    /// 화면 한 장에서 읽어낸 요청 하나.
    public struct Prompt: Equatable, Sendable {
        /// 무엇에 대한 승인인가 (예: `Bash command`). 못 찾으면 빈 문자열.
        public let title: String
        /// 실제 물음 (예: `Do you want to proceed?`).
        public let question: String
        /// 판단 근거 — 실행될 명령·설명. **이게 없으면 사용자는 고를 수 없다.**
        public let body: String
        public let options: [Option]
        /// `Esc to cancel` 이 떠 있는가.
        public let canCancel: Bool
        /// **선택지에 번호가 붙어 있는가.**
        ///
        /// 신뢰 확인 창처럼 번호 없이 커서만 있는 프롬프트가 있다(실측 2026-09-22).
        /// 거기서는 숫자를 눌러도 고를 수 없다 — 커서를 옮겨야 한다.
        public let isNumbered: Bool
        /// 여러 질문을 담은 폼이면 그 진행 상태. 아니면 `nil`.
        public let form: FormProgress?
        /// 여러 개를 고르는 문항이면 그 넘어가기 줄. 아니면 `nil`.
        public let multiSelect: MultiSelect?
        /// 본문에서 덜어낸 설명서 줄 수. **0 이 아니면 화면이 그 사실을 말해야 한다** —
        /// 조용히 지우면 사용자는 보여준 것이 전부라고 믿고 고른다.
        public let hiddenLineCount: Int

        /// **지금 화면에 떠 있는 것이 내가 보여 준 그 물음인가.**
        ///
        /// 카드가 뜬 뒤 사용자가 터미널에서 먼저 답할 수 있다. 그때 카드를 누르면
        /// 키는 **다음 프롬프트**에 꽂힌다 — 보지도 않은 것을 승인하게 된다.
        /// 그래서 보내기 직전에 한 번 더 확인한다.
        ///
        /// 커서 위치(`isSelected`)는 비교하지 않는다. 사용자가 터미널에서 화살표로
        /// 옮겼을 뿐이면 같은 물음이고, 번호의 뜻도 그대로다.
        public func isSameQuestion(as other: Prompt) -> Bool {
            title == other.title
                && question == other.question
                && body == other.body
                && canCancel == other.canCancel
                && isNumbered == other.isNumbered
                && sameForm(as: other)
                && hiddenLineCount == other.hiddenLineCount
                && options.map(\.number) == other.options.map(\.number)
                && options.map(\.label) == other.options.map(\.label)
                // 체크 상태와 커서는 비교하지 않는다 — 터미널에서 체크를 바꿨어도
                // 같은 물음이고, 보낼 키는 그때의 화면으로 다시 계산한다.
                && multiSelect?.advanceLabel == other.multiSelect?.advanceLabel
        }

        /// 폼 비교. 둘 다 여러 개를 고르는 문항이면 탭 구성만 본다(`FormProgress.hasSameSteps`).
        private func sameForm(as other: Prompt) -> Bool {
            guard multiSelect != nil, other.multiSelect != nil,
                  let form, let otherForm = other.form else { return form == other.form }
            return form.hasSameSteps(as: otherForm)
        }

        public init(
            title: String, question: String, body: String,
            options: [Option], canCancel: Bool, hiddenLineCount: Int = 0,
            isNumbered: Bool = true, form: FormProgress? = nil,
            multiSelect: MultiSelect? = nil
        ) {
            self.title = title
            self.question = question
            self.body = body
            self.options = options
            self.canCancel = canCancel
            self.hiddenLineCount = hiddenLineCount
            self.isNumbered = isNumbered
            self.form = form
            self.multiSelect = multiSelect
        }
    }

    // MARK: - 읽기

    /// 화면 한 장에서 프롬프트를 읽는다. 없으면 nil.
    public static func parse(screen: String) -> Prompt? {
        let lines = screen.components(separatedBy: "\n")
        return numbered(lines: lines, screen: screen)
            ?? unnumbered(lines: lines, screen: screen)
    }

    /// 번호 있는 선택지 — 승인 상자·도구 사용·질문 폼.
    private static func numbered(lines: [String], screen: String) -> Prompt? {

        // 선택지 덩어리를 **뒤에서부터** 찾는다 — 화면에 과거 프롬프트가 남아 있어도
        // 지금 묻고 있는 것은 언제나 마지막이다.
        guard let start = lastOptionBlockStart(in: lines) else { return nil }

        let (options, endIndex, multiSelect) = readOptions(from: lines, startingAt: start)
        guard options.count >= 2 else { return nil }

        // **커서가 없으면 프롬프트가 아니다.**
        //
        // claude 는 기다리는 동안 반드시 한 선택지에 `❯` 또는 `>` 를 그린다. 이게 없으면
        // 그냥 화면에 찍힌 번호 목록이다 — 실측 2026-09-21: 에이전트가 쓴 산문의
        // 「1. … 2. … 3. …」 목록을 승인 요청으로 읽어, 사용자가 지울 수 없는 카드가
        // 계속 떴다. 없는 물음을 만들어 내는 것이 놓치는 것보다 나쁘다.
        //
        // 여러 개를 고르는 문항에서는 커서가 번호 없는 넘어가기 줄에 있을 수 있다(실측).
        guard options.contains(where: \.isSelected) || multiSelect?.cursorOnAdvance == true
        else { return nil }

        // **질문은 선택지 바로 위 «한 줄» 이다.**
        //
        // 빈 줄까지 거슬러 올라가 잇던 때가 있었는데, 파일 쓰기 승인처럼 헤더와 질문
        // 사이에 빈 줄이 없는 상자에서는 제목·경로·내용 미리보기가 통째로 질문에
        // 딸려 들어왔다(실측 2026-09-21). 그러면 정작 판단 근거인 본문이 비고,
        // 질문 줄에 구분선이 섞여 읽을 수 없게 된다.
        let questionIndex = lines[..<start].indices.reversed().first {
            !trimmed(lines[$0]).isEmpty && !isRule(lines[$0]) && !isSeparator(lines[$0])
        }
        guard let questionIndex else { return nil }
        let question = stripGutter(trimmed(lines[questionIndex]))
        guard !question.isEmpty else { return nil }

        let header = headerLines(in: lines, before: questionIndex)

        // 두 번째 표식 — 기다리는 동안에만 뜨는 바닥글, 또는 상자의 구분선.
        // 하나만으로는 약하다: 구분선은 산문에도 나온다(실측).
        let canCancel = hasFooter(in: lines, after: endIndex)
        guard canCancel || header.hasRule else { return nil }

        return Prompt(
            title: header.title,
            question: question,
            body: header.body,
            options: options,
            canCancel: canCancel,
            hiddenLineCount: header.hidden,
            isNumbered: true,
            form: FormProgress(inScreen: screen).map {
                multiSelect == nil ? $0 : $0.choosingManyAnswers()
            },
            multiSelect: multiSelect
        )
    }

    /// **번호 없는 선택지.** 신뢰 확인 창이 그렇다:
    ///
    /// ```
    ///  ❯ No, exit
    ///    Yes, I trust this folder
    ///
    ///  Enter to confirm · Esc to cancel
    /// ```
    ///
    /// 조건을 좁게 잡는다. claude 의 **입력창도 `❯` 로 시작**해서, 느슨하게 두면
    /// 사용자가 친 글이 선택지가 된다. 그래서 셋을 모두 요구한다 —
    /// 커서 줄과 **글자 시작 열이 같은 형제 줄**이 있을 것, 빈 줄로 끊기지 않을 것,
    /// 그리고 기다리는 동안에만 뜨는 `Esc to cancel` 이 뒤에 있을 것.
    private static func unnumbered(lines: [String], screen: String) -> Prompt? {
        guard let cursorIndex = lines.indices.reversed().first(where: { isCursorLine(lines[$0]) })
        else { return nil }
        guard let column = textColumn(ofCursorLine: lines[cursorIndex]) else { return nil }

        var start = cursorIndex
        while start > 0, isSibling(lines[start - 1], column: column) { start -= 1 }
        var end = cursorIndex
        while end + 1 < lines.count, isSibling(lines[end + 1], column: column) { end += 1 }
        guard end > start else { return nil }

        let options = (start...end).enumerated().map { offset, index -> Option in
            Option(
                number: offset + 1,
                label: hasCursor(trimmed(lines[index]))
                    ? trimmed(String(trimmed(lines[index]).dropFirst())) : trimmed(lines[index]),
                isSelected: index == cursorIndex)
        }
        guard options.count >= 2, options.allSatisfy({ !$0.label.isEmpty }) else { return nil }

        // 기다리는 동안에만 뜨는 바닥글이 **바로 뒤에** 있어야 한다.
        // 이것이 입력창·인용문과 진짜 선택지를 가른다.
        guard hasFooter(in: lines, after: end + 1) else { return nil }

        guard let questionIndex = lines[..<start].indices.reversed().first(where: {
            !trimmed(lines[$0]).isEmpty && !isRule(lines[$0]) && !isSeparator(lines[$0])
        }) else { return nil }

        let header = headerLines(in: lines, before: questionIndex)
        return Prompt(
            title: header.title,
            question: stripGutter(trimmed(lines[questionIndex])),
            body: header.body,
            options: options,
            canCancel: true,
            hiddenLineCount: header.hidden,
            isNumbered: false,
            form: FormProgress(inScreen: screen))
    }

    // Windows claude.exe는 터미널에 따라 ASCII 커서를 그린다.
    private static func hasCursor(_ text: some StringProtocol) -> Bool {
        text.hasPrefix("❯") || text.hasPrefix(">")
    }

    /// 커서로 시작하되 번호가 붙지 않은 줄.
    private static func isCursorLine(_ line: String) -> Bool {
        let text = trimmed(line)
        guard hasCursor(text), option(inLine: line) == nil else { return false }
        return !trimmed(String(text.dropFirst())).isEmpty
    }

    /// 커서 줄에서 **글자가 시작하는 열**. 형제 줄은 같은 열에서 시작한다.
    private static func textColumn(ofCursorLine line: String) -> Int? {
        guard let marker = line.firstIndex(where: { $0 == "❯" || $0 == ">" }) else { return nil }
        let afterMarker = line.index(after: marker)
        let text = line[afterMarker...].drop { $0 == " " }
        guard !text.isEmpty else { return nil }
        return line.distance(from: line.startIndex, to: text.startIndex)
    }

    private static func isSibling(_ line: String, column: Int) -> Bool {
        guard !trimmed(line).isEmpty else { return false }
        let leading = line.prefix { $0 == " " }.count
        return leading == column
    }

    // MARK: - 답하기

    /// 번호 선택을 tmux `send-keys` 인자로. **한 글자로 보낼 수 있을 때만.**
    ///
    /// 10 이상은 숫자 하나로 고를 수 없다 (claude 가 `1` 을 먼저 먹는다).
    /// 그때는 nil — 화살표로 옮기는 경로가 따로 필요하다는 뜻이고, 부르는 쪽은
    /// 그 사실을 사용자에게 보여야 한다. 조용히 틀린 번호를 보내지 않는다.
    public static func keystroke(forOption number: Int) -> Keystroke? {
        guard (1...9).contains(number) else { return nil }
        return .digit(number)
    }

    /// **어떤 선택지든 고를 수 있는 키 묶음.**
    ///
    /// 9 이하는 숫자 한 글자로 간다 — 짧고, 승인 상자와 질문 폼 양쪽에서 먹는 것이
    /// 실측으로 확인됐다. 10 이상은 한 글자로 못 고르므로(첫 자리를 먼저 먹는다)
    /// **커서를 옮겨서** 고른다. 화살표 이동도 실측으로 확인했다
    /// (2026-09-21: `Down` 3회에 1번 → 4번).
    ///
    /// 예전에는 10 이상이면 `nil` 을 돌려주고 부르는 쪽이 조용히 넘어갔다 —
    /// 카드에는 누를 수 있게 그려 놓고 눌러도 아무 일이 없는 **죽은 단추**였다.
    public static func keystrokes(
        select target: Int, from current: Int, numbered: Bool = true
    ) -> [Keystroke]? {
        guard target >= 1, current >= 1 else { return nil }
        // **번호가 없으면 숫자로 못 고른다.** 화면에 숫자가 없으므로 그 키는
        // 아무 일도 안 하거나 글자로 찍힌다 — 커서를 옮기는 길뿐이다.
        if numbered, let single = keystroke(forOption: target) { return [single] }
        let delta = target - current
        let move: [Keystroke] = Array(
            repeating: delta > 0 ? .down : .up, count: abs(delta))
        return move + [.enter]
    }

    /// **글자를 보내는 키 묶음** — 자리로 옮기고, 치고, 확정한다.
    ///
    /// 빈 글자는 보내지 않는다. 실수로 빈 답이 확정되면 되돌릴 방법이 없다.
    public static func keystrokes(
        type text: String, at target: Int, from current: Int, numbered: Bool
    ) -> [Keystroke]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let move = keystrokes(select: target, from: current, numbered: numbered)
        else { return nil }
        // 커서만 옮기고 **확정은 글자를 친 뒤에** 한다.
        let withoutEnter = move.filter { $0 != .enter }
        return withoutEnter + [.text(trimmed), .enter]
    }

    /// **여러 개를 고르는 문항에 답하는 키 묶음** — 체크를 맞추고 넘어간다.
    ///
    /// `checked` 는 체크돼 있어야 할 번호들이다. 지금 화면과 **다른 것만** 토글한다 —
    /// 사용자가 터미널에서 이미 바꿔 놨을 수 있어서, 늘 보내기 직전 화면으로 계산한다.
    ///
    /// 순서(실측 2026-09-30):
    /// 1. 커서가 넘어가기 줄에 있으면 `↑` 로 선택지에 올린다 — 거기서는 번호 키가 먹지 않는다.
    ///    맨 위에서 `↑` 는 마지막 선택지로 돌아가므로, 넘어가기 줄에서 `↑` 는 그 바로 위다.
    /// 2. 달라진 번호를 누른다. 번호 키는 체크만 토글하고 커서를 옮기지 않는다.
    /// 3. 마지막 체크박스 아래의 넘어가기 줄까지 `↓` 로 내려가 `Enter`.
    ///
    /// 자유 입력(`Type something`)은 건드리지 않는다. 커서가 체크박스가 아닌 줄
    /// (`Chat about this`)에 있거나 번호가 10 이상이면 `nil` — 조용히 틀린 키를 보내지 않는다.
    public static func keystrokes(check checked: Set<Int>, in prompt: Prompt) -> [Keystroke]? {
        guard let multi = prompt.multiSelect else { return nil }
        let boxes = prompt.options.filter { $0.isChecked != nil }
        guard let last = boxes.last?.number else { return nil }

        var keys: [Keystroke] = []
        let cursor: Int
        if multi.cursorOnAdvance {
            keys.append(.up)
            cursor = last
        } else {
            guard let selected = prompt.options.first(where: \.isSelected),
                  selected.isChecked != nil else { return nil }
            cursor = selected.number
        }

        let toggles = boxes.filter { !$0.isTextInput && checked.contains($0.number) != ($0.isChecked ?? false) }
        for option in toggles {
            guard let digit = keystroke(forOption: option.number) else { return nil }
            keys.append(digit)
        }
        keys += Array(repeating: .down, count: last - cursor + 1)
        keys.append(.enter)
        return keys
    }

    /// 취소.
    public static func cancelKeystroke() -> Keystroke { .escape }
    public static func cancelKeystrokes() -> [Keystroke] { [.escape] }

    // MARK: - 내부

    /// `❯ 1. Yes` · `  1. Yes` — 앞의 `❯` 는 선택 표시다.
    private static func option(inLine line: String) -> Option? {
        let text = trimmed(line)
        var rest = Substring(text)
        var selected = false
        if hasCursor(rest) {
            selected = true
            rest = rest.dropFirst().drop { $0 == " " }
        }
        // 번호는 한두 자리. `.` 뒤에 공백이 와야 목록이다.
        let digits = rest.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2,
              let number = Int(digits),
              rest.dropFirst(digits.count).hasPrefix(". ")
        else { return nil }
        var label = String(rest.dropFirst(digits.count + 2)).trimmingCharacters(
            in: .whitespaces)
        var checked: Bool?
        for (box, state) in [("[ ] ", false), ("[✔] ", true)] where label.hasPrefix(box) {
            checked = state
            label = String(label.dropFirst(box.count)).trimmingCharacters(in: .whitespaces)
        }
        guard !label.isEmpty else { return nil }
        return Option(number: number, label: label, isSelected: selected, isChecked: checked)
    }

    /// **1번으로 시작하는** 마지막 선택지 덩어리의 첫 줄.
    private static func lastOptionBlockStart(in lines: [String]) -> Int? {
        lines.indices.reversed().first { option(inLine: lines[$0])?.number == 1 }
    }

    /// 1번부터 이어지는 선택지들. 빈 줄이 나오면 끝이다.
    ///
    /// **번호 없는 들여쓴 줄은 앞 선택지의 이어짐이다** — 페인이 좁으면 긴 라벨이
    /// 접히는데, 거기서 끊으면 «/tmp 접근 허용» 같은 결정적인 부분이 잘려 나간다.
    private static func readOptions(
        from lines: [String], startingAt start: Int
    ) -> ([Option], Int, MultiSelect?) {
        var options: [Option] = []
        var multiSelect: MultiSelect?
        var index = start
        while index < lines.count {
            let line = lines[index]
            if trimmed(line).isEmpty { break }
            // 구분선은 칸막이다 — 라벨에 붙이면 «4. Type something. ────…» 이 되고,
            // 거기서 끊으면 그 아래 선택지를 통째로 잃는다(실측: 질문 폼의 5번).
            if isRule(line) || isSeparator(line) {
                index += 1
                continue
            }
            if let parsed = option(inLine: line) {
                // 번호가 이어지지 않으면 다른 덩어리다.
                guard parsed.number == options.count + 1 else { break }
                options.append(parsed)
            } else if let last = options.last, last.isChecked != nil,
                      let advance = advanceRow(line) {
                // 체크박스 다음의 `Next` · `Submit` 은 라벨의 이어짐이 아니라 넘어가기 줄이다.
                multiSelect = MultiSelect(advanceLabel: advance.label, cursorOnAdvance: advance.cursor)
            } else if let last = options.last {
                options.removeLast()
                options.append(
                    Option(
                        number: last.number,
                        label: last.label + " " + trimmed(line),
                        isSelected: last.isSelected,
                        isChecked: last.isChecked))
            } else {
                break
            }
            index += 1
        }
        return (options, index, multiSelect)
    }

    /// `     Next` · `❯    Submit` — 번호 없는 넘어가기 줄.
    private static func advanceRow(_ line: String) -> (label: String, cursor: Bool)? {
        var text = trimmed(line)
        let cursor = hasCursor(text)
        if cursor { text = trimmed(String(text.dropFirst())) }
        return ["Next", "Submit"].contains(text) ? (text, cursor) : nil
    }

    /// 선택지 위쪽에서 제목과 근거를 가른다.
    ///
    /// 구분선(`────`) 이 프롬프트 상자의 시작이다. 그 위는 이번 물음과 상관없는
    /// 지난 출력이라 읽지 않는다.
    /// 판단 근거가 아니라 **도구 설명서**가 시작되는 자리.
    ///
    /// MCP 도구 프롬프트는 무엇을 실행하는지(`jobFullName: "…"`) 뒤에 그 도구가
    /// 무엇인지·왜 물어보는지를 길게 붙인다 (실측 %30: 본문 7줄 중 4줄). 그건
    /// **고를 때 읽는 것이 아니다** — 남겨 두면 정작 결정적인 인자가 밀려난다.
    /// 필요하면 터미널에 전문이 그대로 있다.
    private static func isDocumentation(_ line: String) -> Bool {
        let markers = ["About the ", "Ask rule ", "/permissions"]
        return markers.contains { line.hasPrefix($0) }
    }

    private static func headerLines(
        in lines: [String], before questionIndex: Int
    ) -> (title: String, body: String, hidden: Int, hasRule: Bool) {
        // 상자의 **위 테두리(실선)** 가 시작점이다. 그 위는 이번 물음과 상관없는 지난 출력이다.
        let ruleIndex = lines[..<questionIndex].indices.reversed().first { isRule(lines[$0]) }

        // **테두리가 안 보이면 위쪽이 잘린 것이다.**
        //
        // 낮은 페인에서는 상자 윗부분이 화면 밖으로 밀려 나간다(실측: 60×14 에서
        // 제목이 사라지고 접힌 `Tip:` 의 뒷조각만 남았다). 그때 아무 줄이나 제목으로
        // 삼으면 **없는 제목을 지어내는** 셈이다. 대신 들여쓴 줄(명령·설명)만 본문으로
        // 살린다 — 접힌 안내문은 왼쪽 끝에서 시작하므로 그렇게 갈린다.
        guard let ruleIndex else {
            let body = lines[max(0, questionIndex - 12)..<questionIndex]
                // **두 칸 이상** 들여쓴 줄만. 실측상 상자 안 들여쓰기는 두 축이다 —
                // 제목·안내문은 한 칸, 명령·설명 블록은 세 칸. 접힌 `Tip:` 의 뒷조각은
                // 한 칸이라 여기서 갈린다.
                .filter { $0.hasPrefix("  ") || $0.hasPrefix("\t") }
                .map { stripGutter(trimmed($0)) }
                .filter { !$0.isEmpty && !$0.hasPrefix("Tip:") }
            return ("", body.joined(separator: "\n"), 0, false)
        }
        let from = ruleIndex + 1

        let content = lines[from..<questionIndex]
            .filter { !isSeparator($0) && !isFormChrome($0) }
            .map(trimmed)
            .filter { !$0.isEmpty && !$0.hasPrefix("Tip:") }

        guard let title = content.first else { return ("", "", 0, true) }
        let rest = content.dropFirst().map { stripGutter($0) }
        let keep = rest.prefix { !isDocumentation($0) }
        return (title, keep.joined(separator: "\n"), rest.count - keep.count, true)
    }

    /// 선택지 덩어리 바로 뒤에 **기다리는 동안에만 뜨는 바닥글**이 있는가.
    ///
    /// 「어디든 있으면 된다」 로 두면 **에이전트가 프롬프트를 인용한 화면**이 걸린다 —
    /// 실측 2026-09-22: 이 창에 신뢰 확인 창을 설명하려고 그대로 옮겨 적었더니
    /// 그 인용문이 승인 요청으로 읽혔다.
    ///
    /// 실물은 예외 없이 **2~3줄 안**에 바닥글이 온다(픽스처 6장 전수). 인용문 뒤에는
    /// 설명이 계속되므로 그 거리에서 갈린다.
    private static let footerWindow = 4

    private static func hasFooter(in lines: [String], after end: Int) -> Bool {
        let upper = min(lines.count, end + footerWindow)
        guard end < upper,
              let footer = lines[end..<upper].firstIndex(where: {
                  $0.contains("Esc to cancel")
              })
        else { return false }

        // **바닥글 아래로는 아무것도 없어야 한다.**
        //
        // 기다리는 프롬프트는 화면 맨 아래를 차지한다. 그 밑에 무언가 더 그려져 있다면
        // 그건 지금 묻고 있는 것이 아니라 **지나간 화면이거나 남이 옮겨 적은 것**이다.
        //
        // 거리만으로는 못 갈랐다(실측 2026-09-22): 에이전트가 신뢰 확인 창을 그대로
        // 인용하자 커서·형제·빈 줄·바닥글이 전부 실물과 같은 간격으로 들어맞았다.
        // 갈라 준 것은 «그 뒤에 설명이 이어진다» 는 사실이다.
        // 실물 6장은 예외 없이 바닥글 뒤 내용이 0줄이다.
        return !lines[(footer + 1)...].contains { !trimmed($0).isEmpty }
    }

    /// 상자의 **위·아래 테두리** — 실선으로만 이뤄진 줄.
    private static func isRule(_ line: String) -> Bool {
        let text = trimmed(line)
        return text.count >= 10 && text.allSatisfy { $0 == "─" }
    }

    /// 상자 **안쪽**을 나누는 점선. 내용이 아니라 칸막이다 — 본문에서 뺀다.
    /// 파일 쓰기 승인이 경로와 미리보기를 이것으로 가른다(실측).
    private static func isSeparator(_ line: String) -> Bool {
        let text = trimmed(line)
        guard text.count >= 10 else { return false }
        return text.allSatisfy { "╌┄┈╍━┅┉".contains($0) }
    }

    /// 질문 폼의 **탭 바** — `←  ☐ 본문 처리  ✔ Submit  →` 같은 줄.
    /// 어느 단계에 있는지 보여주는 장치지 이 물음의 제목이 아니다.
    private static func isFormChrome(_ line: String) -> Bool {
        let text = trimmed(line)
        guard text.contains("☐") || text.contains("✔") else { return false }
        return text.hasPrefix("←") || text.hasSuffix("→")
    }

    /// 본문 왼쪽의 `│` 세로줄은 장식이다 — 명령만 남긴다.
    private static func stripGutter(_ line: String) -> String {
        guard line.hasPrefix("│") else { return line }
        return trimmed(String(line.dropFirst()))
    }

    private static func trimmed(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespaces)
    }
}
