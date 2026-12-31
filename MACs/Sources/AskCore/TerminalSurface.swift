import Foundation

/// 읽고 쓸 수 있는 터미널 조각 하나. tmux 는 페인, iTerm2 는 세션, kitty 는 window,
/// Terminal.app 은 탭이라 부르지만 **우리가 필요로 하는 것은 같다** — 고유 id,
/// 무엇이 돌고 있는지, 어느 폴더인지.
public struct TerminalPane: Equatable, Sendable, Identifiable {
    public let id: String
    public let session: String
    public let command: String
    public let path: String

    public init(id: String, session: String, command: String, path: String) {
        self.id = id
        self.session = session
        self.command = command
        self.path = path
    }

    /// **사람이 읽을 이름.** 세션 이름은 쓰지 않는다 — Scratch 는 로마자로 뭉개
    /// 붙이고(`260921-deseukeutob-wij`), 다른 터미널은 아예 안 준다.
    /// 작업 경로의 마지막 조각이 사용자가 실제로 부르는 이름이다.
    public var displayName: String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? session : name
    }

    /// worktree 안인가. 같은 저장소가 여럿으로 뜨는 자리라, 이게 안 보이면
    /// 어느 쪽이 묻는지를 이름만으로 못 가린다.
    public var isWorktree: Bool { path.contains("/.worktrees/") }
}

/// 되돌려 보낼 키. **터미널마다 표기가 다르다** — tmux 는 `Escape` 라는 이름을
/// 알지만 AppleScript 는 바이트를 원한다. 그래서 여기서는 «무엇을 눌렀는가» 만
/// 정하고, 표기는 각 백엔드가 맡는다.
public enum Keystroke: Equatable, Sendable {
    case digit(Int)
    case escape
    case down
    case up
    case enter
    /// 사용자가 친 글자. **키 이름으로 해석되면 안 된다** — 누가 «Enter» 라고
    /// 답하면 그게 키로 나가 버린다.
    case text(String)

    /// 날것의 바이트. 대부분의 백엔드가 이걸 쓴다.
    public var literal: String {
        switch self {
        case .digit(let number): return String(number)
        case .escape: return "\u{1B}"
        case .down: return "\u{1B}[B"
        case .up: return "\u{1B}[A"
        case .enter: return "\r"
        case .text(let value): return value
        }
    }
}

/// 실행할 명령 하나. **여기서는 만들기만 한다** — 실제로 띄우는 것은 앱이다.
/// 프로세스를 띄우는 코드에는 테스트가 안 붙지만, 무엇을 띄울지에는 붙는다.
public struct ShellInvocation: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]

    public init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }
}

/// 터미널 하나를 다루는 규칙.
public protocol TerminalBackendRules {
    /// 지금 있는 조각들을 훑는 명령.
    static func listPanes() -> ShellInvocation
    static func parsePanes(_ output: String) -> [TerminalPane]
    /// **지금 보이는 한 화면**을 뜨는 명령.
    static func capture(pane: String) -> ShellInvocation
    /// 모든 페인을 **한 번에** 뜨는 명령. 못 하면 `nil` — 부르는 쪽이 하나씩 뜬다.
    ///
    /// 프로세스를 띄우는 비용이 캡처 자체보다 훨씬 크다(실측: 75ms vs 2.5ms).
    /// 묶을 수 있는 백엔드는 묶는다.
    static func captureAll(panes: [String], marker: String) -> ShellInvocation?
    /// 묶어 뜬 결과를 페인별로 가른다.
    static func parseCaptures(_ output: String, marker: String) -> [String: String]

    static func send(_ keystrokes: [Keystroke], to pane: String) -> ShellInvocation
    /// 이 터미널에 답을 보낼 때 **그 창이 앞으로 나와야 하는가.**
    /// 참이면 사용자가 다른 창에 타이핑하던 것이 끊긴다 — 화면이 그 사실을 말해야 한다.
    static var stealsFocusOnSend: Bool { get }
}

/// 글자를 친 뒤 **화면이 따라올 때까지 기다리는 시간.**
///
/// 실측 2026-09-22: 자리 이동(`4`)·글자·확정(`Enter`) 을 한 번에 보내면 claude 가
/// 셋을 **같은 화면 상태로** 처리해서, 글자는 어디에도 안 들어가고 원래 골라져 있던
/// 1번이 확정됐다(「Glance」 로 두 번 재현). 0.4초씩 띄우자 친 글자가 그대로 들어갔다.
public let keystrokeStepPause: Duration = .milliseconds(400)

extension TerminalBackendRules {
    /// **글자가 섞이면 나눠 보낸다.** 키만이면 예전처럼 한 번이다.
    ///
    /// 나누는 이유는 위 `keystrokeStepPause` 에 적었다 — 한 번에 보내면 claude 가
    /// 자리 이동을 반영하기 전에 확정을 먹는다. 부르는 쪽은 단계 사이에 그만큼 쉰다.
    public static func sendSteps(_ keystrokes: [Keystroke], to pane: String) -> [ShellInvocation] {
        var steps: [ShellInvocation] = []
        var run: [Keystroke] = []
        func flush() {
            guard !run.isEmpty else { return }
            steps.append(send(run, to: pane))
            run = []
        }
        for keystroke in keystrokes {
            switch keystroke {
            // 글자와 번호는 **한 단계씩**. 번호 여러 개를 한 번에 보내면 claude 가 같은
            // 화면 상태로 처리해 체크 토글이 통째로 사라졌다(실측 2026-09-30, 여러 개 고르는 문항).
            case .text, .digit:
                flush()
                steps.append(send([keystroke], to: pane))
            default:
                run.append(keystroke)
            }
        }
        flush()
        return steps
    }

    /// 기본은 «묶지 못한다» — AppleScript 백엔드들이 그렇다.
    public static func captureAll(panes: [String], marker: String) -> ShellInvocation? { nil }
    public static func parseCaptures(_ output: String, marker: String) -> [String: String] { [:] }
}

/// 지금 이 백엔드로 터미널을 볼 수 있는가.
///
/// **못 보면 위젯은 조용히 죽는다.** 마스코트만 떠 있고 영원히 아무것도 잡지 않는데,
/// 사용자 눈에는 「묻는 게 없구나」 와 구별되지 않는다(실측 2026-09-21: Terminal.app
/// 으로 바꿨더니 Apple Event 가 시간 초과했고 화면은 평소와 똑같았다).
/// 그래서 상태를 들고 다니며 화면이 말하게 한다.
public enum BackendHealth: Equatable, Sendable {
    case ok
    /// 실행 파일을 이 기기에서 찾지 못했다.
    case missing
    /// 찾았지만 붙지 못했다 — 서버가 없거나, 응답이 없거나, 권한이 막혔다.
    case unreachable
    /// 목록은 읽혔지만 하나 이상의 화면을 읽지 못했다.
    case captureFailed

    /// 화면에 띄울 말. 정상이면 `nil`.
    public func notice(for kind: TerminalBackendKind) -> (title: String, detail: String)? {
        switch self {
        case .ok:
            return nil
        case .missing:
            return (
                "\(kind.title): 찾지 못했습니다",
                "설정에서 다른 터미널을 고르거나 설치한 뒤 다시 실행하세요.")
        case .unreachable:
            return (
                "\(kind.title): 붙지 못했습니다",
                kind == .kitty
                    ? "kitty 의 remote control 이 꺼져 있을 수 있습니다 (allow_remote_control)."
                    : "터미널이 응답하지 않습니다. 실행 중인지, 권한이 허용돼 있는지 확인하세요.")
        case .captureFailed:
            return ("\(kind.title): 일부 화면을 읽지 못했습니다",
                    "해당 카드의 이전 관측은 유지됩니다. 터미널 상태를 확인하세요.")
        }
    }
}

/// 고를 수 있는 터미널.
public enum TerminalBackendKind: String, CaseIterable, Sendable, Codable {
    case tmux
    case terminalApp = "terminal-app"
    case iterm2
    case kitty

    public var title: String {
        switch self {
        case .tmux: return "tmux"
        case .terminalApp: return "Terminal.app"
        case .iterm2: return "iTerm2"
        case .kitty: return "kitty"
        }
    }

    /// **이 기기에서 실제로 확인한 것인가.**
    ///
    /// 확인하지 못한 백엔드를 확인한 것처럼 내보내면, 처음 쓰는 사람이 버그를
    /// 대신 만난다. 그래서 설정 화면이 이걸 그대로 표시한다.
    public var isVerified: Bool {
        switch self {
        case .tmux, .terminalApp: return true
        case .iterm2, .kitty: return false
        }
    }

    public var rules: any TerminalBackendRules.Type {
        switch self {
        case .tmux: return TmuxBackend.self
        case .terminalApp: return TerminalAppBackend.self
        case .iterm2: return ITerm2Backend.self
        case .kitty: return KittyBackend.self
        }
    }
}
