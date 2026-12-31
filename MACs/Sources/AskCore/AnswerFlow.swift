import Foundation

public enum AnswerFlow {
    public enum Action: Sendable {
        case select(Int, String?)
        /// 여러 개를 고르는 문항 — 체크돼 있어야 할 번호들로 맞추고 넘어간다.
        case check(Set<Int>)
        case cancel
    }

    public enum Result: Equatable, Sendable {
        case sent
        case changed
        case failed
    }

    /// 실제 실행기만 주입하면 화면 변경·부분 전송 실패를 터미널 없이 검증할 수 있다.
    public static func perform(
        _ request: AskRequest, action: Action,
        run: @escaping @Sendable (ShellInvocation) -> String?
    ) async -> Result {
        let rules = request.backend.rules
        guard let screen = run(rules.capture(pane: request.pane.id)) else { return .failed }
        guard let fresh = PromptParse.parse(screen: screen),
              fresh.isSameQuestion(as: request.prompt)
        else { return .changed }

        let keys: [Keystroke]
        switch action {
        case .cancel:
            guard fresh.canCancel else { return .changed }
            keys = PromptParse.cancelKeystrokes()
        case .select(let target, let text):
            guard let option = fresh.options.first(where: { $0.number == target }) else {
                return .changed
            }
            if text != nil && !option.isTextInput { return .changed }
            let current = fresh.options.first(where: \.isSelected)?.number ?? 1
            let result = text.map {
                PromptParse.keystrokes(type: $0, at: target, from: current,
                                       numbered: fresh.isNumbered)
            } ?? PromptParse.keystrokes(select: target, from: current,
                                        numbered: fresh.isNumbered)
            guard let result else { return .failed }
            keys = result
        case .check(let checked):
            // 체크박스가 아닌 번호가 섞였으면 다른 물음이다.
            let boxes = Set(fresh.options.filter { $0.isChecked != nil }.map(\.number))
            guard fresh.multiSelect != nil, checked.isSubset(of: boxes) else { return .changed }
            guard let result = PromptParse.keystrokes(check: checked, in: fresh) else { return .failed }
            keys = result
        }

        for (index, step) in rules.sendSteps(keys, to: request.pane.id).enumerated() {
            guard !Task.isCancelled else { return .failed }
            if index > 0 {
                do { try await Task.sleep(for: keystrokeStepPause) }
                catch { return .failed }
            }
            guard !Task.isCancelled else { return .failed }
            guard run(step) != nil else { return .failed }
        }
        return .sent
    }
}
