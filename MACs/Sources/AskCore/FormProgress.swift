import Foundation

/// 폼의 한 단계.
public struct FormStep: Equatable, Sendable {
    public let title: String
    public let isAnswered: Bool
    public let isSubmit: Bool

    public init(title: String, isAnswered: Bool, isSubmit: Bool) {
        self.title = title
        self.isAnswered = isAnswered
        self.isSubmit = isSubmit
    }
}

/// **여러 질문을 담은 폼이 어디까지 왔는가.**
///
/// claude 의 질문 폼은 탭 바로 진행을 보여 준다 (실측 2026-09-22):
///
/// ```
/// ←  ☐ 본문 처리  ☐ 3줄 구성  ✔ Submit  →     아직 둘 다 미답
/// ←  ☒ 색상 테마  ☐ 폰트 크기  ✔ Submit  →     하나 답함 — 지금 두 번째
/// ←  ☒ 색상 테마  ☒ 폰트 크기  ✔ Submit  →     다 답함 — 제출 화면
///  ☐ 위젯 이름                                 질문이 하나면 화살표도 Submit 도 없다
/// ```
///
/// 하나씩 답하면 **저절로 다음 질문으로 넘어가고** 마지막 뒤에는 제출 화면이 뜬다.
/// 동작 자체는 카드가 이미 따라가지만, 그 사실이 화면에 안 보이면 사용자는 **끝없이
/// 이어지는 별개의 물음**으로 읽는다. 그래서 몇 번째인지 함께 보여 준다.
public struct FormProgress: Equatable, Sendable {
    public let steps: [FormStep]
    /// **지금 문항이 여러 개를 고르는 문항인가.** 그런 문항은 체크하면 탭이 `☒` 가 되지만
    /// 넘어가지 않는다(실측 2026-09-30) — 그래서 「답한 것 다음이 지금」 이라는 가정이 깨진다.
    /// 몇 번째인지 화면 글자로는 알 수 없으므로 번호를 지어내지 않는다.
    public private(set) var choosingMany = false

    /// Submit 을 뺀 질문 수.
    public var total: Int { steps.filter { !$0.isSubmit }.count }
    public var answeredCount: Int { steps.filter { !$0.isSubmit && $0.isAnswered }.count }
    /// 질문을 다 답해 제출만 남았는가.
    /// 여러 개를 고르는 문항은 제출 단계가 아니다 — 진짜 제출 단계는 검토 화면뿐이다.
    public var isSubmitStage: Bool { !choosingMany && total > 0 && answeredCount == total }

    /// 화면에 띄울 한 줄. **질문이 하나뿐이면 말하지 않는다** —
    /// 「1문항 중 1번째」 는 아무것도 알려 주지 않으면서 자리만 차지한다.
    public var label: String? {
        guard total > 1 else { return nil }
        if choosingMany { return "\(total)문항 폼 — 여러 개 고르기" }
        if isSubmitStage { return "제출 — \(total)문항 답함" }
        return "\(total)문항 중 \(answeredCount + 1)번째"
    }

    public init(steps: [FormStep]) { self.steps = steps }

    /// 여러 개를 고르는 문항에서 읽은 탭 바.
    public func choosingManyAnswers() -> FormProgress {
        var copy = self
        copy.choosingMany = true
        return copy
    }

    /// **탭 구성만** 같은가 — 답함 표시는 빼고. 여러 개를 고르는 문항은 터미널에서
    /// 하나만 체크해도 `☐` 가 `☒` 로 바뀌는데, 그건 다른 물음이 된 것이 아니다.
    public func hasSameSteps(as other: FormProgress) -> Bool {
        steps.map(\.title) == other.steps.map(\.title)
            && steps.map(\.isSubmit) == other.steps.map(\.isSubmit)
    }

    /// 탭 바 한 줄에서 읽는다. 탭 바가 아니면 `nil`.
    public init?(line: String) {
        var text = line.trimmingCharacters(in: .whitespaces)
        guard text.contains("☐") || text.contains("☒") || text.contains("✔") else { return nil }
        // 양 끝의 이동 화살표는 장치다.
        if text.hasPrefix("←") { text = String(text.dropFirst()) }
        if text.hasSuffix("→") { text = String(text.dropLast()) }

        // 탭 사이는 **두 칸 이상**으로 벌어져 있다 — 제목 안의 한 칸과 갈린다.
        let parts = text.components(separatedBy: "  ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var steps: [FormStep] = []
        for part in parts {
            guard let marker = part.first, "☐☒✔".contains(marker) else { continue }
            let title = String(part.dropFirst()).trimmingCharacters(in: .whitespaces)
            steps.append(
                FormStep(
                    title: title,
                    isAnswered: marker == "☒",
                    isSubmit: marker == "✔"))
        }
        guard !steps.isEmpty else { return nil }
        self.steps = steps
    }

    /// 화면에서 탭 바를 찾는다.
    public init?(inScreen screen: String) {
        for line in screen.components(separatedBy: "\n") {
            if let found = FormProgress(line: line) {
                self = found
                return
            }
        }
        return nil
    }
}
