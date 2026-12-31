import AppKit
import ImageIO
import SwiftUI
import AskCore

/// 눈으로 못 볼 때 쓰는 창.
///
/// 이 앱은 «떠 있는 창» 이라 화면을 떠서 보는 것이 자연스러운 검증인데, 화면 기록
/// 권한이 없는 환경(에이전트·CI)에서는 캡처가 통째로 검정으로 나온다(실측). 그래서
/// **감지**와 **그림**을 각각 따로 꺼내 볼 수 있게 둔다.
enum Diagnostics {

    /// `--scan [백엔드]` — 지금 무엇을 읽어냈는지 그대로 찍는다.
    @MainActor
    static func scan(_ kind: TerminalBackendKind, timing: Bool = false) -> Int32 {
        print("백엔드: \(kind.title)\(kind.isVerified ? "" : "  (미검증)")")
        guard TerminalRunner.isAvailable(kind) else {
            print("\(kind.title): 이 기기에서 찾지 못했습니다")
            return 1
        }
        // **위젯이 쓰는 그 경로를 그대로 쓴다.**
        //
        // 여기서 따로 훑던 때가 있었는데, 그러면 진단이 실제 동작과 다른 것을 잰다 —
        // 배치 캡처를 넣고도 이 명령은 옛 경로를 돌아 «개선이 안 됐다» 고 보고했다
        // (실측 2026-09-21). 진단은 본체를 재야 진단이다.
        let start = Date()
        let result = AskModel.scanResult(kind)
        let elapsed = Date().timeIntervalSince(start)

        guard result.reachable else {
            print("\(kind.title): 붙지 못했습니다")
            if let notice = BackendHealth.unreachable.notice(for: kind) { print("  \(notice.detail)") }
            return 1
        }
        let requests = result.requests
        print("조각 \(result.panes.count)개")
        if timing { print("  한 바퀴: \(String(format: "%.0f", elapsed * 1000))ms") }

        for request in requests {
            let pane = request.pane
            let prompt = request.prompt
            print("""

                ── \(pane.id)  \(pane.displayName)\(pane.isWorktree ? "  (worktree)" : "")
                   제목: \(prompt.title)
                   질문: \(prompt.question)
                   본문: \(prompt.body.replacingOccurrences(of: "\n", with: " ⏎ "))
                   선택: \(prompt.options.map { "\($0.number).\($0.label)\($0.isSelected ? "←" : "")" }.joined(separator: "  "))
                   생략: \(prompt.hiddenLineCount)줄
                   진행: \(prompt.form?.label ?? "-")
                """)
        }
        let found = requests.count
        if found > 0 && kind.rules.stealsFocusOnSend {
            print("주의: 이 백엔드로 답하면 그 터미널 창이 앞으로 나옵니다")
        }
        print("\n묻고 있는 조각 \(found)개")
        return 0
    }

    /// `--snapshot <경로> [상태]` — 카드를 그대로 PNG 로 뜬다.
    ///
    /// 실제 요청이 없으면 픽스처로 그린다. **그림을 보는 것이 목적이라** 터미널
    /// 상태와 무관하게 언제나 한 장이 나와야 한다.
    @MainActor
    static func snapshot(
        to path: String, state: WidgetState, settings: AskSettings,
        placement: Placement = Placement(growsLeft: true, growsUp: true),
        transparent: Bool = false
    ) -> Int32 {
        let request = AskModel.scan(settings.primaryBackend).first ?? Self.fixture
        let view = WidgetBody(
            state: state,
            request: state == .idle ? nil : request,
            waitingCount: state == .queued ? 2 : 0,
            gifPath: DefaultMascot.resolve(settings.gif(for: state), for: state),
            stealsFocus: settings.primaryBackend.rules.stealsFocusOnSend,
            placement: placement,
            menu: nil,
            onChoose: { _ in }, onType: { _, _ in }, onCancel: {})
            .padding(Design.gap)
            // 투명도를 확인할 때는 바탕을 깔지 않는다 — 깔면 그게 곧 배경이라
            // 「박스가 없어졌는지」를 그림으로 판정할 수 없다.
            .background(transparent ? Color.clear : Color.black)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else {
            print("렌더 실패")
            return 1
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("저장: \(path)  (\(Int(image.size.width))×\(Int(image.size.height)) pt · \(state.title))")
            return 0
        } catch {
            print("쓰기 실패: \(error.localizedDescription)")
            return 1
        }
    }

    /// `--gifinfo <경로>` — 그림이 몇 장으로 펼쳐졌는지. **프레임이 1장이면
    /// 움직이지 않는다** — 고른 파일이 GIF 가 아니거나 한 장짜리라는 뜻이다.
    @MainActor
    static func gifInfo(_ path: String) -> Int32 {
        guard let animation = ImageLoader.load(path) else {
            print("읽지 못했습니다: \(path)")
            return 1
        }
        let total = animation.totalDuration
        print("""
            프레임 \(animation.frames.count)장 · 한 바퀴 \(String(format: "%.2f", total))초
            움직임: \(animation.isAnimated ? "있음" : "없음 (정지 화면)")
            크기: \(Int(animation.frames[0].size.width))×\(Int(animation.frames[0].size.height))
            """)
        // 알파가 살아 있는지. 여기서 죽으면 박스를 지워도 네모로 보인다.
        if let first = animation.frames.first,
           let cg = first.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let alphaInfo: String
            switch cg.alphaInfo {
            case .none: alphaInfo = "none (알파 없음)"
            case .premultipliedLast: alphaInfo = "premultipliedLast"
            case .premultipliedFirst: alphaInfo = "premultipliedFirst"
            case .last: alphaInfo = "last"
            case .first: alphaInfo = "first"
            case .noneSkipLast: alphaInfo = "noneSkipLast (알파 없음)"
            case .noneSkipFirst: alphaInfo = "noneSkipFirst (알파 없음)"
            case .alphaOnly: alphaInfo = "alphaOnly"
            @unknown default: alphaInfo = "unknown"
            }
            print("알파: \(alphaInfo)  비트 \(cg.bitsPerPixel)bpp")
        }

        // 서로 다른 시점이 서로 다른 장을 돌려주는지 — 돌고 있다는 증거.
        if animation.isAnimated {
            let a = animation.frame(at: 0)
            let b = animation.frame(at: total / 2)
            print("0초와 \(String(format: "%.2f", total / 2))초가 다른 장: \(a !== b)")
        }
        return 0
    }

    private static func ms(since start: Date) -> String {
        String(format: "%.0fms", Date().timeIntervalSince(start) * 1000)
    }

    /// `--verify-answer <페인> <번호>` — **보내지 않고** 보낼 수 있는지만 본다.
    ///
    /// 답하기 직전의 재확인은 이 앱에서 가장 위험한 자리다(틀리면 보지도 않은 것을
    /// 승인한다). 그런데 카드를 눌러야만 지나가는 경로라 실물 검증이 어려웠다.
    /// 키는 한 자도 보내지 않으므로 살아 있는 프롬프트에 대고 안전하게 쓸 수 있다.
    @MainActor
    static func verifyAnswer(pane: String, option: Int, kind: TerminalBackendKind) -> Int32 {
        guard let screen = TerminalRunner.run(kind.rules.capture(pane: pane)) else {
            print("페인을 읽지 못했습니다: \(pane)")
            return 1
        }
        guard let fresh = PromptParse.parse(screen: screen) else {
            print("보내지 않음 — 지금 이 페인은 묻고 있지 않습니다")
            return 2
        }
        let current = fresh.options.first(where: \.isSelected)?.number ?? 1
        guard let keys = PromptParse.keystrokes(
            select: option, from: current, numbered: fresh.isNumbered) else {
            print("보내지 않음 — \(option)번을 고를 방법이 없습니다")
            return 2
        }
        print("""
            지금 화면의 물음: \(fresh.question)\(fresh.isNumbered ? "" : "  (번호 없음 — 커서로 고른다)")
            선택지: \(fresh.options.map { "\($0.number).\($0.label.prefix(28))\($0.isSelected ? "←" : "")" }.joined(separator: "  "))
            \(option)번을 고르려면: \(keys.map { "\($0)" }.joined(separator: " + "))
            """)
        return 0
    }

    /// `--snapshot-settings <경로>` — 설정 창을 그대로 PNG 로.
    @MainActor
    static func snapshotSettings(to path: String) -> Int32 {
        let store = SettingsStore()
        let view = SettingsView(store: store, onChange: {}).content
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else { print("렌더 실패"); return 1 }
        try? png.write(to: URL(fileURLWithPath: path))
        print("저장: \(path)  (\(Int(image.size.width))×\(Int(image.size.height)) pt)")
        return 0
    }

    static let fixture = AskRequest(
        backend: .tmux,
        pane: TerminalPane(
            id: "%48", session: "scratch-sample", command: "claude",
            path: "/Users/you/work/demo-workspace"),
        prompt: PromptParse.Prompt(
            title: "Bash command",
            question: "Do you want to proceed?",
            body: "touch /tmp/askbox-sample-target.txt && ls -l /tmp/askbox-sample-target.txt\nCreate empty file and list it",
            options: [
                .init(number: 1, label: "Yes", isSelected: true),
                .init(
                    number: 2,
                    label: "Yes, and allow access to /tmp and touch /tmp/askbox-sample-target.txt commands",
                    isSelected: false),
                .init(
                    number: 3,
                    label: "Yes, and switch to auto mode · auto mode handles these prompts for you",
                    isSelected: false),
                .init(number: 4, label: "No", isSelected: false),
            ],
            canCancel: true))
}
