import Foundation

/// **기본이자 유일하게 전부 검증된 백엔드.**
///
/// tmux 는 터미널 프로그램을 가리지 않는다 — Terminal.app 에서 열든 VS Code 에서
/// 열든 그 안이 tmux 면 똑같이 읽고 쓴다. «어디서 실행하든» 이라는 요구의 실질적인
/// 답이 이것이고, 나머지 백엔드는 tmux 를 안 쓰는 사람을 위한 것이다.
public enum TmuxBackend: TerminalBackendRules {

    /// 구분자는 탭이다 — 경로에 공백과 한글이 들어가 공백으로는 못 가른다.
    private static let separator = "\t"

    public static var stealsFocusOnSend: Bool { false }

    /// **`-u` 를 뺄 수 없다.** GUI 앱에는 LANG 이 없고, 그때 tmux 3.7 은 포맷 출력의
    /// 탭을 `_` 로 바꾼다 — 줄이 한 칸이 돼 페인이 0개로 읽힌다(2026-10-12 실측).
    public static func listPanes() -> ShellInvocation {
        ShellInvocation(
            executable: "tmux",
            arguments: [
                "-u", "list-panes", "-a", "-F",
                ["#{session_name}", "#{pane_id}", "#{pane_current_command}",
                 "#{pane_current_path}"].joined(separator: separator),
            ])
    }

    /// **지금 보이는 한 장.** claude 는 alternate screen 이라 스크롤백이 없어,
    /// `-S` 로 과거를 달라고 해도 돌아올 것이 없다.
    public static func capture(pane: String) -> ShellInvocation {
        ShellInvocation(executable: "tmux", arguments: ["capture-pane", "-p", "-t", pane])
    }

    /// **모든 페인을 한 번에.** tmux 는 `;` 를 독립 인자로 주면 명령을 이어 실행한다.
    ///
    /// 페인마다 따로 띄우면 앱에서는 회당 75ms 가 붙어(셸의 30배) 12개에 930ms 다 —
    /// 폴링 주기의 절반이다. 묶으면 한 번의 비용으로 끝난다(실측 0.00초).
    ///
    /// 마커에 `%` 를 직접 넣으면 tmux 가 먹어 버려 `MARK%54` 가 `MARK54` 로 나온다.
    /// 그래서 `#{pane_id}` 포맷으로 tmux 가 채우게 한다.
    public static func captureAll(panes: [String], marker: String) -> ShellInvocation? {
        guard !panes.isEmpty else { return nil }
        var arguments: [String] = []
        for pane in panes {
            if !arguments.isEmpty { arguments.append(";") }
            arguments += [
                "display-message", "-p", "-t", pane, "\(marker)#{pane_id}\(marker)",
                ";", "capture-pane", "-p", "-t", pane,
            ]
        }
        return ShellInvocation(executable: "tmux", arguments: arguments)
    }

    public static func parseCaptures(_ output: String, marker: String) -> [String: String] {
        var captures: [String: String] = [:]
        var current: String?
        var buffer: [String] = []

        func flush() {
            if let current {
                captures[current] = buffer.joined(separator: "\n")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
            }
            buffer = []
        }

        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(marker), trimmed.hasSuffix(marker),
               trimmed.count > marker.count * 2 {
                flush()
                current = String(trimmed.dropFirst(marker.count).dropLast(marker.count))
            } else if current != nil {
                buffer.append(line)
            }
            // 마커 앞의 줄은 버린다 — 로그인 셸의 rc 경고가 섞여 들어온다.
        }
        flush()
        return captures
    }

    /// tmux 는 키 이름을 안다 — 바이트로 보내는 것보다 이쪽이 안전하다.
    /// 여러 키는 **한 번의 호출**로 보낸다. 나눠 보내면 그사이 화면이 바뀔 수 있다.
    public static func send(_ keystrokes: [Keystroke], to pane: String) -> ShellInvocation {
        // **사용자가 친 글자는 `-l` 로 보낸다.**
        //
        // `-l` 없이 보내면 tmux 가 먼저 **키 이름으로 해석**한다. 누가 답으로
        // 「Enter」 나 「Up」 이라고 쓰면 그게 글자가 아니라 키로 나가고, 그 순간
        // 엉뚱한 선택지가 확정된다. 그래서 글자 구간만 따로 떼어 `-l` 로 보낸다.
        //
        // `-l` 은 호출 단위라 한 번에 섞을 수 없어, tmux 의 명령 이어쓰기(`;`)로
        // 한 호출 안에서 구간을 나눈다 — 나눠 보내면 그사이 화면이 바뀐다.
        var arguments: [String] = []
        var pending: [String] = []

        func flushKeys() {
            guard !pending.isEmpty else { return }
            if !arguments.isEmpty { arguments.append(";") }
            arguments += ["send-keys", "-t", pane] + pending
            pending = []
        }

        for keystroke in keystrokes {
            switch keystroke {
            case .text(let value):
                flushKeys()
                if !arguments.isEmpty { arguments.append(";") }
                arguments += ["send-keys", "-t", pane, "-l", value]
            case .digit(let number): pending.append(String(number))
            case .escape: pending.append("Escape")
            case .down: pending.append("Down")
            case .up: pending.append("Up")
            case .enter: pending.append("Enter")
            }
        }
        flushKeys()
        return ShellInvocation(executable: "tmux", arguments: arguments)
    }

    /// **어긋난 줄은 버린다.** tmux 를 로그인 셸로 감싸 부르면 사용자 rc 의 경고가
    /// 섞여 들어온다. 그걸 페인으로 오해하면 없는 페인에 키를 보내게 된다.
    public static func parsePanes(_ output: String) -> [TerminalPane] {
        output.components(separatedBy: "\n").compactMap { line in
            let fields = line.components(separatedBy: separator)
            guard fields.count == 4, fields[1].hasPrefix("%"), !fields[3].isEmpty
            else { return nil }
            return TerminalPane(
                id: fields[1], session: fields[0], command: fields[2], path: fields[3])
        }
    }
}
