import Foundation

/// AppleScript 로 말을 거는 백엔드들이 공유하는 조각.
enum AppleScript {
    /// 줄 단위로 읽어야 하므로 레코드 구분자를 눈에 안 띄는 것으로 쓴다.
    static let fieldSeparator = "\u{001F}"
    static let recordSeparator = "\u{001E}"

    /// **응답을 무한정 기다리지 않는다.** Apple Event 의 기본 대기는 길어서,
    /// 터미널이 바쁘면 폴링 한 바퀴가 통째로 멈춘다 (실측 2026-09-21: `-1712` 시간 초과).
    /// 5초면 살아 있는 터미널은 충분히 답한다.
    static func invocation(_ source: String) -> ShellInvocation {
        ShellInvocation(
            executable: "osascript",
            arguments: ["-e", "with timeout of 5 seconds\n\(source)\nend timeout"])
    }

    /// AppleScript 문자열 리터럴. 따옴표와 역슬래시만 막으면 된다.
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func parseRecords(_ output: String) -> [[String]] {
        output.components(separatedBy: recordSeparator)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.components(separatedBy: fieldSeparator) }
    }
}

/// **Terminal.app — 읽기는 되고 쓰기는 창을 앞으로 끌어온다.**
///
/// 실측 2026-09-21: `contents of selected tab` 으로 화면을 읽는 것은 확인했다.
/// 쓰기는 다르다 — `do script` 는 줄 끝에 리턴을 붙여 버려 메뉴 한 글자를 보내는
/// 데 못 쓰고, System Events 의 `keystroke` 는 **맨 앞 창으로** 간다. 그래서
/// 이 백엔드로 답하려면 그 터미널이 활성화되고, 사용자가 다른 창에 쓰던 것이 끊긴다.
/// 그 사실을 숨기지 않는다 (`stealsFocusOnSend`).
public enum TerminalAppBackend: TerminalBackendRules {

    public static var stealsFocusOnSend: Bool { true }

    public static func listPanes() -> ShellInvocation {
        AppleScript.invocation("""
            set out to ""
            tell application "Terminal"
              repeat with w from 1 to (count of windows)
                repeat with t from 1 to (count of tabs of window w)
                  set theTab to tab t of window w
                  try
                    set procs to processes of theTab
                    set procName to item (count of procs) of procs
                  on error
                    set procName to ""
                  end try
                  try
                    set ttyName to tty of theTab
                  on error
                    set ttyName to ""
                  end try
                  set out to out & ("w" & w & "t" & t) & "\(AppleScript.fieldSeparator)" & ¬
                    ("Terminal " & w) & "\(AppleScript.fieldSeparator)" & procName & ¬
                    "\(AppleScript.fieldSeparator)" & ttyName & "\(AppleScript.recordSeparator)"
                end repeat
              end repeat
            end tell
            return out
            """)
    }

    /// Terminal.app 은 **작업 폴더를 주지 않는다** — tty 만 준다. 그래서 이름 자리에
    /// tty 가 들어간다. 경로가 필요하면 tty 에서 되짚어야 하는데, 그건 이 타입이
    /// 할 일이 아니다 (프로세스 조회가 필요하다).
    public static func parsePanes(_ output: String) -> [TerminalPane] {
        AppleScript.parseRecords(output).compactMap { fields in
            guard fields.count == 4, !fields[0].isEmpty, !fields[3].isEmpty else { return nil }
            return TerminalPane(
                id: fields[0] + "|" + fields[3], session: fields[1],
                command: fields[2], path: fields[3])
        }
    }

    public static func capture(pane: String) -> ShellInvocation {
        guard let (window, tab, tty) = coordinates(pane) else {
            return AppleScript.invocation("error \"Invalid Terminal pane\"")
        }
        if let tty {
            return AppleScript.invocation("""
                tell application "Terminal"
                  repeat with targetWindow in windows
                    repeat with targetTab in tabs of targetWindow
                      if (tty of targetTab) is \(AppleScript.quoted(tty)) then
                        return contents of targetTab
                      end if
                    end repeat
                  end repeat
                end tell
                error "Terminal tab disappeared"
                """)
        }
        return AppleScript.invocation("""
            tell application "Terminal" to return contents of tab \(tab) of window \(window)
            """)
    }

    /// **창을 앞으로 끌어온 뒤** 키를 보낸다. 순서를 바꾸면 키가 엉뚱한 앱으로 간다.
    public static func send(_ keystrokes: [Keystroke], to pane: String) -> ShellInvocation {
        guard let (window, tab, tty) = coordinates(pane) else {
            return AppleScript.invocation("error \"Invalid Terminal pane\"")
        }
        let actions = keystrokes.map { keystroke -> String in
            switch keystroke {
            case .digit(let number):
                return "keystroke \(AppleScript.quoted(String(number)))"
            case .text(let value):
                // 글자는 그대로 친다 — 키 이름으로 해석되지 않는다.
                return "keystroke \(AppleScript.quoted(value))"
            // 이 넷은 문자로 못 보낸다 — 키 코드로만 간다.
            case .escape: return "key code 53"
            case .down: return "key code 125"
            case .up: return "key code 126"
            case .enter: return "key code 36"
            }
        }
        let script = actions
            .map { action in """
                tell application "Terminal"
                  if (selected tab of front window) is not targetTab then error "Terminal tab changed"
                end tell
                tell application "System Events"
                  if not (frontmost of process "Terminal") then error "Terminal lost focus"
                  tell process "Terminal" to \(action)
                end tell
                """ }
            .joined(separator: "\ndelay 0.05\n")
        let targetLookup: String
        if let tty {
            targetLookup = """
                set targetWindow to missing value
                set targetTab to missing value
                repeat with candidateWindow in windows
                  repeat with candidateTab in tabs of candidateWindow
                    if (tty of candidateTab) is \(AppleScript.quoted(tty)) then
                      set targetWindow to candidateWindow
                      set targetTab to candidateTab
                      exit repeat
                    end if
                  end repeat
                  if targetWindow is not missing value then exit repeat
                end repeat
                if targetWindow is missing value then error "Terminal tab disappeared"
                """
        } else {
            targetLookup = """
                if \(window) > (count of windows) then error "Terminal window disappeared"
                set targetWindow to window \(window)
                if \(tab) > (count of tabs of targetWindow) then error "Terminal tab disappeared"
                set targetTab to tab \(tab) of targetWindow
                """
        }
        return AppleScript.invocation("""
            tell application "Terminal"
              \(targetLookup)
              activate
              set selected tab of targetWindow to targetTab
              set index of targetWindow to 1
            end tell
            delay 0.15
            \(script)
            """)
    }

    /// 잘못된 좌표는 실패시킨다. 첫 탭으로 대체하면 다른 승인에 입력될 수 있다.
    private static func coordinates(_ pane: String) -> (Int, Int, String?)? {
        let parts = pane.split(separator: "|", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count),
              let location = parts.first, location.hasPrefix("w"),
              let tIndex = location.firstIndex(of: "t"),
              let window = Int(location[location.index(after: location.startIndex)..<tIndex]),
              let tab = Int(location[location.index(after: tIndex)...]),
              window > 0, tab > 0
        else { return nil }
        let tty = parts.count == 2 ? String(parts[1]) : nil
        guard tty != "" else { return nil }
        return (window, tab, tty)
    }
}

/// **iTerm2 — 이 기기에 설치돼 있지 않아 동작을 확인하지 못했다.**
///
/// 명령은 iTerm2 의 공개 AppleScript 사전을 근거로 썼다. 포커스를 안 뺏는 것이
/// 장점이지만, **그 장점도 검증된 것이 아니다.** 설정 화면이 «미검증» 으로 표시한다.
public enum ITerm2Backend: TerminalBackendRules {

    public static var stealsFocusOnSend: Bool { false }

    public static func listPanes() -> ShellInvocation {
        AppleScript.invocation("""
            set out to ""
            tell application "iTerm2"
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with s in sessions of t
                    try
                      set thePath to (variable s named "session.path")
                    on error
                      set thePath to ""
                    end try
                    set out to out & (id of s) & "\(AppleScript.fieldSeparator)" & ¬
                      (name of w) & "\(AppleScript.fieldSeparator)" & (name of s) & ¬
                      "\(AppleScript.fieldSeparator)" & thePath & "\(AppleScript.recordSeparator)"
                  end repeat
                end repeat
              end repeat
            end tell
            return out
            """)
    }

    public static func parsePanes(_ output: String) -> [TerminalPane] {
        AppleScript.parseRecords(output).compactMap { fields in
            guard fields.count == 4, !fields[0].isEmpty else { return nil }
            return TerminalPane(
                id: fields[0], session: fields[1], command: fields[2], path: fields[3])
        }
    }

    public static func capture(pane: String) -> ShellInvocation {
        AppleScript.invocation("""
            tell application "iTerm2"
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with s in sessions of t
                    if (id of s) is \(AppleScript.quoted(pane)) then return contents of s
                  end repeat
                end repeat
              end repeat
            end tell
            return ""
            """)
    }

    /// `newline:false` 가 핵심이다 — 메뉴는 한 글자를 기다리지, 줄을 기다리지 않는다.
    public static func send(_ keystrokes: [Keystroke], to pane: String) -> ShellInvocation {
        let text = keystrokes.map(\.literal).joined()
        return AppleScript.invocation("""
            tell application "iTerm2"
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with s in sessions of t
                    if (id of s) is \(AppleScript.quoted(pane)) then
                      write s text \(AppleScript.quoted(text)) newline NO
                      return
                    end if
                  end repeat
                end repeat
              end repeat
            end tell
            error "iTerm2 session disappeared"
            """)
    }
}
