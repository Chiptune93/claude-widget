import Testing
import Foundation
@testable import AskCore

@Suite("tmux 백엔드 — 유일하게 전부 실증된 경로")
struct TmuxBackendTests {

    @Test("페인 목록은 경로에 안 나오는 구분자로 뽑는다")
    func listPanes() {
        let call = TmuxBackend.listPanes()
        #expect(call.executable == "tmux")
        // GUI 앱에는 LANG 이 없다. tmux 3.7 은 그때 포맷 출력의 탭을 `_` 로 바꿔
        // 페인이 0개가 된다 — `-u` 로 UTF-8 을 강제한다.
        #expect(Array(call.arguments.prefix(2)) == ["-u", "list-panes"])
        #expect(call.arguments.contains("-a"))
        let format = call.arguments.last ?? ""
        #expect(format.contains("#{pane_current_path}"))
        // 공백으로 가르면 «260918-Code Review Bot» 이 세 조각이 된다.
        #expect(format.contains("\t"))
    }

    @Test("화면 뜨기는 보이는 한 장만")
    func capture() {
        #expect(TmuxBackend.capture(pane: "%48").arguments == ["capture-pane", "-p", "-t", "%48"])
    }

    @Test("키는 tmux 가 아는 이름으로 — 바이트로 보내지 않는다")
    func sendKeys() {
        #expect(TmuxBackend.send([.digit(3)], to: "%48").arguments == ["send-keys", "-t", "%48", "3"])
        #expect(
            TmuxBackend.send([.escape], to: "%48").arguments == ["send-keys", "-t", "%48", "Escape"])
        // 여러 키는 한 번의 호출로 — 나눠 보내면 그사이 화면이 바뀐다.
        #expect(
            TmuxBackend.send([.down, .down, .enter], to: "%7").arguments
                == ["send-keys", "-t", "%7", "Down", "Down", "Enter"])
    }

    @Test("실측 형식을 읽는다 — 공백·한글 경로 포함")
    func parsesRealListing() {
        let output = """
            demo-notes-0c951611\t%14\tclaude\t/Users/you/work/notes
            demo-review-bot-c98bd395\t%39\t2.1.278\t/Users/you/work/code review bot
            demo-desktop-widget-de8f639c\t%46\t2.1.278\t/Users/you/work/데스크톱 위젯
            """
        let panes = TmuxBackend.parsePanes(output)
        #expect(panes.count == 3)
        #expect(panes[1].path.hasSuffix("code review bot"))
        #expect(panes[2].displayName == "데스크톱 위젯")
    }

    @Test("rc 잡음은 버린다")
    func skipsNoise() {
        let panes = TmuxBackend.parsePanes("gitstatus: warning\nsess\t%1\tclaude\t/tmp\n\n")
        #expect(panes.map(\.id) == ["%1"])
    }

    @Test("포커스를 빼앗지 않는다 — 이게 tmux 를 기본으로 두는 이유다")
    func keepsFocus() {
        #expect(TmuxBackend.stealsFocusOnSend == false)
    }
}

@Suite("Terminal.app 백엔드")
struct TerminalAppBackendTests {

    @Test("osascript 로 말을 건다")
    func usesOsascript() {
        #expect(TerminalAppBackend.listPanes().executable == "osascript")
    }

    @Test("창·탭 좌표를 id 로 삼고 되짚는다")
    func roundTripsCoordinates() {
        let source = TerminalAppBackend.capture(pane: "w2t3").arguments.joined()
        #expect(source.contains("tab 3 of window 2"))
    }

    @Test("좌표가 어긋나면 실패한다")
    func fallsBackSafely() {
        let source = TerminalAppBackend.capture(pane: "쓰레기").arguments.joined()
        #expect(source.contains("error"))
        #expect(source.contains("tab 1 of window 1") == false)
    }

    @Test("Escape 는 문자가 아니라 key code 53")
    func escapeUsesKeyCode() {
        let source = TerminalAppBackend.send([.escape], to: "w1t1").arguments.joined()
        #expect(source.contains("key code 53"))
    }

    @Test("보내기 전에 창을 앞으로 끌어온다 — 순서가 바뀌면 키가 딴 데로 간다")
    func activatesBeforeSending() throws {
        let source = TerminalAppBackend.send([.digit(2)], to: "w1t1").arguments.joined()
        let activate = try #require(source.range(of: "activate"))
        let keystroke = try #require(source.range(of: "keystroke"))
        #expect(activate.lowerBound < keystroke.lowerBound)
    }

    @Test("읽기와 보내기 모두 탭 tty를 확인한다")
    func checksTabIdentity() {
        let pane = "w2t3|/dev/ttys011"
        let capture = TerminalAppBackend.capture(pane: pane).arguments.joined()
        let send = TerminalAppBackend.send([.digit(2)], to: pane).arguments.joined()
        #expect(capture.contains("tty of targetTab"))
        #expect(send.contains("tty of candidateTab"))
        #expect(send.contains("set selected tab of targetWindow to targetTab"))
        #expect(send.contains("selected tab of front window"))
        #expect(send.contains("/dev/ttys011"))
    }

    @Test("포커스를 빼앗는다는 사실을 숨기지 않는다")
    func admitsFocusTheft() {
        #expect(TerminalAppBackend.stealsFocusOnSend == true)
    }

    @Test("목록 레코드를 읽는다")
    func parsesRecords() {
        let output = "w1t1\u{1F}Terminal 1\u{1F}login\u{1F}/dev/ttys011\u{1E}"
        let panes = TerminalAppBackend.parsePanes(output)
        #expect(panes.count == 1)
        #expect(panes[0].id == "w1t1|/dev/ttys011")
        #expect(panes[0].command == "login")
    }
}

@Suite("kitty 백엔드 (미검증 — 이 기기에 kitty 가 없다)")
struct KittyBackendTests {

    @Test("스크롤백이 아니라 보이는 화면을 요구한다")
    func capturesScreenOnly() {
        let args = KittyBackend.capture(pane: "7").arguments
        #expect(args.contains("--extent"))
        #expect(args.contains("screen"))
        #expect(args.contains("id:7"))
    }

    @Test("`--` 뒤에 보낸다 — 숫자가 옵션으로 먹히지 않게")
    func guardsAgainstOptionParsing() throws {
        let args = KittyBackend.send([.digit(2)], to: "7").arguments
        let dashdash = try #require(args.firstIndex(of: "--"))
        #expect(args[dashdash + 1] == "2")
    }

    @Test("중첩 JSON 에서 쓰는 조각만 꺼낸다")
    func parsesNestedJSON() {
        let json = """
            [{"tabs":[{"title":"work","windows":[
              {"id":7,"foreground_processes":[{"cmdline":["/opt/homebrew/bin/claude"],"cwd":"/Users/you/repo"}]}
            ]}]}]
            """
        let panes = KittyBackend.parsePanes(json)
        #expect(panes.count == 1)
        #expect(panes[0].id == "7")
        #expect(panes[0].command == "claude")
        #expect(panes[0].displayName == "repo")
    }

    @Test("어긋난 JSON 은 빈 목록 — 터지지 않는다")
    func survivesGarbage() {
        #expect(KittyBackend.parsePanes("not json").isEmpty)
        #expect(KittyBackend.parsePanes("").isEmpty)
    }
}

@Suite("백엔드 선택")
struct BackendKindTests {

    @Test("검증 여부를 사실대로 말한다 — 확인 못 한 것을 확인한 척하지 않는다")
    func reportsVerification() {
        #expect(TerminalBackendKind.tmux.isVerified)
        #expect(TerminalBackendKind.terminalApp.isVerified)
        #expect(TerminalBackendKind.iterm2.isVerified == false)
        #expect(TerminalBackendKind.kitty.isVerified == false)
    }

    @Test("설정 파일에 남는 이름은 안정적이어야 한다")
    func hasStableRawValues() {
        #expect(TerminalBackendKind.terminalApp.rawValue == "terminal-app")
        #expect(TerminalBackendKind(rawValue: "kitty") == .kitty)
    }
}

@Suite("한 번에 뜨기 — 페인마다 프로세스를 띄우지 않는다")
struct BatchCaptureTests {

    /// 실측 2026-09-21: 앱에서 `tmux` 를 한 번 띄우는 데 **75ms** 가 든다(셸에서는 2.5ms).
    /// 페인 12개면 930ms — 폴링 주기 2초의 절반을 프로세스 만드는 데 쓴다.
    /// 한 번으로 묶으면 같은 일이 한 번의 비용으로 끝난다.
    @Test("한 번의 호출에 모든 페인이 들어간다")
    func buildsSingleInvocation() throws {
        let call = try #require(TmuxBackend.captureAll(panes: ["%1", "%2"], marker: "MK"))
        let args = call.arguments
        #expect(call.executable == "tmux")
        // tmux 는 `;` 를 **독립된 인자**로 받아야 명령 구분으로 본다.
        #expect(args.contains(";"))
        #expect(args.filter { $0 == "capture-pane" }.count == 2)
        #expect(args.contains("%1") && args.contains("%2"))
        // 마커는 `#{pane_id}` 로 만든다 — `%` 를 직접 넣으면 tmux 가 먹어 버린다(실측).
        #expect(args.contains { $0.contains("#{pane_id}") })
    }

    @Test("마커로 갈라 페인별 화면을 돌려준다")
    func splitsByMarker() {
        let output = """
            MK%1MK
            first line
            second line
            MK%2MK
            other pane
            """
        let captures = TmuxBackend.parseCaptures(output, marker: "MK")
        #expect(captures["%1"] == "first line\nsecond line")
        #expect(captures["%2"] == "other pane")
    }

    @Test("마커 앞의 잡음은 버린다 — rc 경고가 섞여 들어온다")
    func ignoresLeadingNoise() {
        let captures = TmuxBackend.parseCaptures("gitstatus: warning\nMK%1MK\nhello", marker: "MK")
        #expect(captures.count == 1)
        #expect(captures["%1"] == "hello")
    }

    @Test("빈 화면도 항목으로 남는다 — 없는 것과 빈 것은 다르다")
    func keepsEmptyCapture() {
        let captures = TmuxBackend.parseCaptures("MK%1MK\nMK%2MK\nx", marker: "MK")
        #expect(captures["%1"] == "")
        #expect(captures["%2"] == "x")
    }

    @Test("배치를 못 하는 백엔드는 nil — 부르는 쪽이 하나씩 뜬다")
    func otherBackendsOptOut() {
        #expect(TerminalAppBackend.captureAll(panes: ["w1t1"], marker: "MK") == nil)
        #expect(ITerm2Backend.captureAll(panes: ["1"], marker: "MK") == nil)
        #expect(KittyBackend.captureAll(panes: ["1"], marker: "MK") == nil)
    }
}

@Suite("붙지 못했을 때 화면이 말한다")
struct BackendHealthTests {

    @Test("정상이면 아무 말도 하지 않는다")
    func silentWhenOk() {
        #expect(BackendHealth.ok.notice(for: .tmux) == nil)
    }

    @Test("못 찾음과 못 붙음은 다른 말이다 — 할 일이 다르다")
    func distinguishesCauses() {
        let missing = BackendHealth.missing.notice(for: .kitty)
        let unreachable = BackendHealth.unreachable.notice(for: .kitty)
        #expect(missing?.title.contains("찾지 못했습니다") == true)
        #expect(unreachable?.title.contains("붙지 못했습니다") == true)
        #expect(missing?.detail != unreachable?.detail)
    }

    @Test("kitty 는 원인이 대개 정해져 있다 — 그걸 짚어 준다")
    func kittyHint() {
        #expect(
            BackendHealth.unreachable.notice(for: .kitty)?.detail.contains("remote control") == true)
        #expect(
            BackendHealth.unreachable.notice(for: .tmux)?.detail.contains("remote control") == false)
    }

    @Test("AppleScript 는 무한정 기다리지 않는다")
    func appleScriptHasTimeout() {
        let source = TerminalAppBackend.listPanes().arguments.joined()
        #expect(source.contains("with timeout of"))
        #expect(source.contains("end timeout"))
    }
}

@Suite("사용자가 친 글자를 키로 해석하지 않는다")
struct LiteralTextTests {

    /// `-l` 없이 보내면 tmux 가 먼저 **키 이름으로 해석**한다.
    /// 누가 답으로 「Enter」 라고 쓰면 그게 키로 나가 엉뚱한 선택지가 확정된다.
    @Test("글자 구간은 -l 로 나간다")
    func textUsesLiteral() throws {
        let args = TmuxBackend.send([.digit(4), .text("Enter"), .enter], to: "%7").arguments
        // 한 호출 안에서 `;` 로 구간을 나눈다 — 나눠 보내면 그사이 화면이 바뀐다.
        #expect(args.filter { $0 == ";" }.count == 2)
        let literalIndex = try #require(args.firstIndex(of: "-l"))
        #expect(args[literalIndex + 1] == "Enter", "글자는 -l 바로 뒤에 온다")
        // 확정용 Enter 는 키로 나가야 한다.
        #expect(args.last == "Enter")
    }

    @Test("글자가 없으면 예전처럼 한 번에 나간다")
    func plainKeysStaySimple() {
        #expect(
            TmuxBackend.send([.digit(3)], to: "%7").arguments
                == ["send-keys", "-t", "%7", "3"])
        #expect(
            TmuxBackend.send([.down, .enter], to: "%7").arguments
                == ["send-keys", "-t", "%7", "Down", "Enter"])
    }

    @Test("공백이 든 글자도 한 덩어리로 간다")
    func keepsSpacesTogether() {
        let args = TmuxBackend.send([.text("ClaudeAsk 위젯")], to: "%7").arguments
        #expect(args == ["send-keys", "-t", "%7", "-l", "ClaudeAsk 위젯"])
    }
}

@Suite("글자는 나눠 보낸다 — 한 번에 보내면 버려진다")
struct SendStepsTests {

    /// 실측 2026-09-22: `4` · 글자 · `Enter` 를 한 호출로 보내자 claude 가 셋을 같은
    /// 화면 상태로 처리해, 글자는 사라지고 원래 골라져 있던 1번이 확정됐다.
    @Test("자리 이동 · 글자 · 확정이 세 단계로 갈린다")
    func splitsAtText() {
        let steps = TmuxBackend.sendSteps([.digit(4), .text("체인테스트"), .enter], to: "%7")
        #expect(steps.count == 3)
        #expect(steps[0].arguments == ["send-keys", "-t", "%7", "4"])
        #expect(steps[1].arguments == ["send-keys", "-t", "%7", "-l", "체인테스트"])
        #expect(steps[2].arguments == ["send-keys", "-t", "%7", "Enter"])
    }

    @Test("키만이면 예전처럼 한 번이다")
    func keysStaySingle() {
        let steps = TmuxBackend.sendSteps([.down, .down, .enter], to: "%7")
        #expect(steps.count == 1)
        #expect(steps[0].arguments == ["send-keys", "-t", "%7", "Down", "Down", "Enter"])
    }

    @Test("창을 앞으로 끌어오는 백엔드에서도 같은 규칙이다")
    func appliesToEveryBackend() {
        #expect(TerminalAppBackend.sendSteps([.digit(4), .text("x"), .enter], to: "w1t1").count == 3)
        #expect(KittyBackend.sendSteps([.digit(2)], to: "7").count == 1)
    }
}
