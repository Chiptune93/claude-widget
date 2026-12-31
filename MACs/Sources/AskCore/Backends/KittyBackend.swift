import Foundation

/// **kitty — 이 기기에 설치돼 있지 않아 동작을 확인하지 못했다.**
///
/// kitty 는 remote control 이 켜져 있을 때만 말을 받는다
/// (`allow_remote_control yes` 또는 `kitty -o allow_remote_control=yes`). 꺼져 있으면
/// 세 명령이 전부 실패하는데, **그건 버그가 아니라 설정이다** — 앱은 그 사실을
/// 사용자에게 그대로 전한다.
public enum KittyBackend: TerminalBackendRules {

    public static var stealsFocusOnSend: Bool { false }

    public static func listPanes() -> ShellInvocation {
        ShellInvocation(executable: "kitty", arguments: ["@", "ls"])
    }

    public static func capture(pane: String) -> ShellInvocation {
        ShellInvocation(
            executable: "kitty",
            // `--extent screen` — 스크롤백이 아니라 지금 보이는 화면. 다른 백엔드와 같은 의미.
            arguments: ["@", "get-text", "--match", "id:\(pane)", "--extent", "screen"])
    }

    public static func send(_ keystrokes: [Keystroke], to pane: String) -> ShellInvocation {
        ShellInvocation(
            executable: "kitty",
            arguments: [
                "@", "send-text", "--match", "id:\(pane)", "--",
                keystrokes.map(\.literal).joined(),
            ])
    }

    /// `kitty @ ls` 는 os_window → tab → window 로 중첩된 JSON 을 준다.
    /// 우리가 쓰는 조각만 꺼낸다 — 스키마가 바뀌어도 나머지는 무시한다.
    public static func parsePanes(_ output: String) -> [TerminalPane] {
        guard let data = output.data(using: .utf8),
              let osWindows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }

        return osWindows.flatMap { osWindow -> [TerminalPane] in
            let tabs = osWindow["tabs"] as? [[String: Any]] ?? []
            return tabs.flatMap { tab -> [TerminalPane] in
                let tabTitle = tab["title"] as? String ?? ""
                let windows = tab["windows"] as? [[String: Any]] ?? []
                return windows.compactMap { window in
                    guard let id = window["id"] as? Int else { return nil }
                    let processes = window["foreground_processes"] as? [[String: Any]] ?? []
                    let cmdline = processes.last?["cmdline"] as? [String] ?? []
                    let cwd = processes.last?["cwd"] as? String
                        ?? window["cwd"] as? String ?? ""
                    return TerminalPane(
                        id: String(id),
                        session: tabTitle,
                        command: (cmdline.first as NSString?)?.lastPathComponent ?? "",
                        path: cwd)
                }
            }
        }
    }
}
