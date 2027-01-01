import AppKit
import SwiftUI
import AskCore

/// **포커스를 빼앗지 않는 상주 패널.**
///
/// 사용자가 다른 창에 글을 쓰는 중에 이게 키를 가져가면, 승인하려던 타이핑이
/// 엉뚱한 데로 간다 — 이 앱이 막으려던 것과 같은 종류의 사고다.
final class AskPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    private let store = SettingsStore()
    private lazy var model = AskModel(store: store)
    private let panelState = PanelState()
    private var panel: AskPanel?
    private var settingsWindow: NSWindow?

    /// 창이 아니라 **마스코트**의 자리를 기억한다. 사용자가 둔 것은 마스코트이고,
    /// 창은 카드가 생길 때마다 커졌다 작아진다.
    private var mascotOrigin: CGPoint?
    /// 우리가 옮기는 중인가 — 사용자의 끌기와 구별해야 자리가 미끄러지지 않는다.
    private var isRepositioning = false

    private let metrics = PanelMetrics(
        mascot: Mascot.size, padding: Design.gap, gap: Design.gap)

    static func main() {
        let arguments = CommandLine.arguments

        // 눈으로 못 보는 환경을 위한 경로. 창을 띄우지 않고 끝낸다.
        if arguments.contains("--scan") {
            let kind = backendArgument(arguments) ?? loadedBackend()
            exit(MainActor.assumeIsolated { Diagnostics.scan(kind, timing: arguments.contains("--timing")) })
        }
        if let index = arguments.firstIndex(of: "--snapshot") {
            let path = index + 1 < arguments.count ? arguments[index + 1] : "scratch-ask-card.png"
            let state = stateArgument(arguments) ?? .asking
            let placement = Placement(
                growsLeft: !arguments.contains("--grow-right"),
                growsUp: !arguments.contains("--grow-down"))
            let transparent = arguments.contains("--transparent")
            exit(MainActor.assumeIsolated {
                Diagnostics.snapshot(
                    to: path, state: state, settings: loadedSettings(),
                    placement: placement, transparent: transparent)
            })
        }

        // 로그인 항목은 설정 창 없이도 다룰 수 있어야 한다 — `make uninstall` 이 이걸 쓰고,
        // 설치 직후 한 번에 켜고 싶은 경우도 있다.
        if arguments.contains("--login-status") || arguments.contains("--login-on")
            || arguments.contains("--login-off") {
            exit(MainActor.assumeIsolated { loginCommand(arguments) })
        }

        // 이미 도는 위젯에게 «설정 열어라» 고 알린다. 안 돌고 있으면 아무 일도 없다.
        if arguments.contains("--window-report") {
            DistributedNotificationCenter.default().postNotificationName(
                reportNotification, object: nil, userInfo: nil, deliverImmediately: true)
            print("창 상태 보고를 요청했습니다")
            exit(0)
        }

        if arguments.contains("--settings") {
            DistributedNotificationCenter.default().postNotificationName(
                openSettingsNotification, object: nil, userInfo: nil, deliverImmediately: true)
            print("설정 열기를 요청했습니다 (위젯이 실행 중이어야 합니다)")
            exit(0)
        }

        if let index = arguments.firstIndex(of: "--verify-answer"), index + 2 < arguments.count {
            let pane = arguments[index + 1]
            let option = Int(arguments[index + 2]) ?? 1
            let kind = backendArgument(arguments) ?? loadedBackend()
            exit(MainActor.assumeIsolated {
                Diagnostics.verifyAnswer(pane: pane, option: option, kind: kind)
            })
        }

        if let index = arguments.firstIndex(of: "--snapshot-settings"), index + 1 < arguments.count {
            exit(MainActor.assumeIsolated { Diagnostics.snapshotSettings(to: arguments[index + 1]) })
        }

        if let index = arguments.firstIndex(of: "--gifinfo"), index + 1 < arguments.count {
            exit(MainActor.assumeIsolated { Diagnostics.gifInfo(arguments[index + 1]) })
        }

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        // 도크에도 메뉴바에도 자리를 잡지 않는다. 창 하나가 전부다.
        application.setActivationPolicy(.accessory)
        application.run()
    }

    /// `--login-on` · `--login-off` · `--login-status`
    @MainActor
    private static func loginCommand(_ arguments: [String]) -> Int32 {
        if arguments.contains("--login-on") {
            if let failure = LoginItem.setEnabled(true) {
                print("켜지 못했습니다: \(failure)")
                return 1
            }
        } else if arguments.contains("--login-off") {
            if let failure = LoginItem.setEnabled(false) {
                print("끄지 못했습니다: \(failure)")
                return 1
            }
        }
        let state = LoginItem.state
        let report = """
            로그인 시 자동 실행: \(state.summary)
            번들: \(LoginItem.bundleDescription)
            """
        print(report)
        // `open` 으로 띄우면 stdout 이 어디에도 안 남는다. 같은 내용을 파일로도 남겨
        // LaunchServices 경유 실행에서 무슨 일이 있었는지 볼 수 있게 한다.
        let log = SettingsStore.fileURL.deletingLastPathComponent()
            .appendingPathComponent("login.log")
        try? FileManager.default.createDirectory(
            at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? report.write(to: log, atomically: true, encoding: .utf8)
        if state == .needsApproval {
            print("↳ 시스템 설정 → 일반 → 로그인 항목에서 claude-widget 을 켜 주세요")
        }
        // 「허용 필요」는 실패가 아니다 — 등록은 됐고 사람의 승인만 남았다.
        return state == .unavailable ? 1 : 0
    }

    // MARK: - 인자

    private static func backendArgument(_ arguments: [String]) -> TerminalBackendKind? {
        guard let index = arguments.firstIndex(of: "--backend"), index + 1 < arguments.count
        else { return nil }
        return TerminalBackendKind(rawValue: arguments[index + 1])
    }

    private static func stateArgument(_ arguments: [String]) -> WidgetState? {
        guard let index = arguments.firstIndex(of: "--state"), index + 1 < arguments.count
        else { return nil }
        return WidgetState(rawValue: arguments[index + 1])
    }

    private static func loadedSettings() -> AskSettings {
        guard let data = try? Data(contentsOf: SettingsStore.fileURL),
              let decoded = try? JSONDecoder().decode(AskSettings.self, from: data)
        else { return .default }
        return decoded
    }

    private static func loadedBackend() -> TerminalBackendKind { loadedSettings().primaryBackend }

    // MARK: - 생명주기

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = AskPanel(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 120),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // 창 그림자를 쓰지 않는다. 투명 마스코트에 소프트 그림자가 붙으면 픽셀아트가
        // 뭉개지고, 어두운 표면에서는 어차피 그림자가 읽히지 않는다 — 위계는 경계선이 세운다.
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        // 스페이스를 옮겨도 따라온다 — 막힌 세션은 어느 화면에 있든 막힌 것이다.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.delegate = self

        // **창 크기는 NSHostingController 가 몬다.**
        //
        // `NSHostingView.fittingSize` 로 잡으면 실행 직후 0×0 이 나온다 — SwiftUI 가
        // 아직 레이아웃하지 않았기 때문이다. 그걸로 창 크기를 정하면 0×0 창이 되고,
        // 안쪽이 레이아웃할 자리가 없어 계속 0 으로 남는 교착이 된다.
        let controller = NSHostingController(
            rootView: WidgetRoot(model: model, store: store, panel: panelState) {
                [self] in contextMenu()
            })
        controller.sizingOptions = [.preferredContentSize]
        panel.contentViewController = controller

        restoreMascotOrigin(for: panel)
        panel.orderFrontRegardless()
        self.panel = panel

        model.start()

        // **클릭 말고도 들어갈 문을 하나 둔다.** 우클릭이 안 먹는 상황에서
        // 설정을 못 열면 앱을 조작할 방법이 없어진다.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(remoteOpenSettings),
            name: Self.openSettingsNotification, object: nil)

        // 창이 어디에 어떤 크기로 있는지 **앱이 직접 말한다.** 화면 기록 권한이 없으면
        // 눈으로 볼 길이 없고, 접근성 조회는 **디스플레이가 꺼져 있는 동안 창을 못 본다**
        // (실측 2026-09-22 · 아래). 그때도 이 보고는 그대로 나온다.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(remoteReport),
            name: Self.reportNotification, object: nil)
    }

    static let openSettingsNotification = Notification.Name("io.github.chiptune93.askbox.openSettings")
    static let reportNotification = Notification.Name("io.github.chiptune93.askbox.report")

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    /// 사용자가 옮기면 **마스코트의 새 자리**가 기준이 된다.
    func windowDidMove(_ notification: Notification) {
        guard !isRepositioning, let panel, notification.object as? NSWindow === panel
        else { return }
        let origin = metrics.mascotOrigin(
            windowFrame: panel.frame, placement: panelState.placement)
        mascotOrigin = origin
        UserDefaults.standard.set(NSStringFromPoint(origin), forKey: Self.originKey)
        updatePlacement()
    }

    /// 카드가 생기거나 사라져 창 크기가 바뀌었다. **마스코트는 한 픽셀도 움직이면 안 된다.**
    ///
    /// AppKit 은 왼쪽 아래를 붙잡고 창을 키운다. 그대로 두면 카드가 뜰 때마다
    /// 마스코트가 미끄러져 사용자가 둔 자리가 무너진다.
    func windowDidResize(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel else { return }
        repositionToMascot()
    }

    /// 마스코트가 놓인 사분면으로 카드가 자랄 방향을 다시 정한다.
    private func updatePlacement() {
        guard let origin = mascotOrigin else { return }
        let rect = CGRect(
            origin: origin, size: CGSize(width: metrics.mascot, height: metrics.mascot))
        // **`frame` 이지 `visibleFrame` 이 아니다.** 사용자가 Dock 위나 메뉴바 옆에
        // 갖다 놓는 것도 그 사람의 선택이다 — 자유롭게 옮기라고 해 놓고 «작업 영역»
        // 밖이라고 물리면 앞뒤가 안 맞는다.
        let screens = NSScreen.screens.map(\.frame)
        guard let screen = Placement.screen(containing: CGPoint(x: rect.midX, y: rect.midY), in: screens)
            ?? screens.first
        else { return }
        let next = Placement(mascot: rect, screen: screen)
        let available = next.growsUp ? screen.maxY - rect.maxY : rect.minY - screen.minY
        panelState.maximumCardHeight = max(120, min(600, available - metrics.gap - metrics.padding - 32))
        guard next != panelState.placement else { return }
        panelState.placement = next
        // 방향이 바뀌면 창 안에서 마스코트가 앉는 모서리도 바뀐다 — 다시 맞춘다.
        repositionToMascot()
    }

    private func repositionToMascot() {
        guard let panel, let origin = mascotOrigin else { return }
        let target = metrics.windowOrigin(
            mascotOrigin: origin, windowSize: panel.frame.size,
            placement: panelState.placement)
        guard abs(panel.frame.origin.x - target.x) > 0.5
            || abs(panel.frame.origin.y - target.y) > 0.5
        else { return }
        isRepositioning = true
        panel.setFrameOrigin(target)
        isRepositioning = false
    }

    // MARK: - 메뉴

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let settings = NSMenuItem(
            title: "설정…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "종료", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @objc private func menuOpenSettings() { openSettings() }

    /// **분산 알림 콜백은 메인 스레드 보장이 없다.**
    ///
    /// `@objc` 진입점은 액터 격리 검사를 우회하므로, `@MainActor` 클래스라도 다른
    /// 스레드에서 그대로 불린다. 거기서 `NSWindow` 와 SwiftUI 를 만들면 AttributeGraph
    /// 가 레이아웃 도중 터진다 — 설정을 열 때마다 앱이 죽었다(실측 2026-09-21,
    /// `NSHostingView.layout()` 에서 SIGABRT).
    @objc private func remoteReport() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.writeReport() }
        }
    }

    private func writeReport() {
        let lines: [String]
        if let panel {
            let content = panel.contentViewController?.view.frame ?? .zero
            lines = [
                "패널: \(panel.frame)",
                "내용: \(content)",
                "보임: \(panel.isVisible)  화면밖: \(panel.isOnActiveSpace ? "아니오" : "예")",
                "레벨: \(panel.level.rawValue)  알파: \(panel.alphaValue)",
                "마스코트자리: \(mascotOrigin.map { "\($0)" } ?? "없음")",
                "배치: 왼쪽으로=\(panelState.placement.growsLeft) 위로=\(panelState.placement.growsUp)",
                "대기: \(model.queue.items.count)건",
                "실행버전: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "개발 빌드")",
                "빌드시각: \(Bundle.main.object(forInfoDictionaryKey: "AskboxBuildTimestamp") as? String ?? "개발 빌드")",
                "감시상태: \(model.watcherState.rawValue)",
                "마지막훅수신: \(model.lastHookReceived?.ISO8601Format() ?? "미수신")",
                "최근캡처실패: \(model.lastCaptureFailure?.ISO8601Format() ?? "없음")",
                "스캔횟수: \(model.scanCount) 최근페인수: \(model.lastScanPaneCount) 소요ms: \(model.lastScanMilliseconds ?? 0)",
            ]
        } else {
            lines = ["패널이 없습니다"]
        }
        let log = SettingsStore.fileURL.deletingLastPathComponent()
            .appendingPathComponent("window.log")
        try? lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
    }

    @objc private func remoteOpenSettings() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.openSettings() }
        }
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - 설정

    private func openSettings() {
        if let settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(store: store, model: model, onResetPosition: { [weak self] in self?.resetMascotPosition() }) { [self] in model.settingsChanged() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 620),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "claude-widget 설정"
        // 위젯 패널과 같은 이유로 컨트롤러에 맡긴다 — 안쪽 크기에 맞춰 창이 잡힌다.
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = [.preferredContentSize]
        window.contentViewController = controller
        window.isReleasedWhenClosed = false
        window.center()
        // 설정은 **일부러** 앱을 앞으로 부른다 — 여기서는 사용자가 조작해야 한다.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        settingsWindow = window
    }

    private static let originKey = "mascotOrigin"

    private func resetMascotPosition() {
        guard let panel else { return }
        UserDefaults.standard.removeObject(forKey: Self.originKey)
        restoreMascotOrigin(for: panel)
        if let mascotOrigin {
            UserDefaults.standard.set(NSStringFromPoint(mascotOrigin), forKey: Self.originKey)
        }
        panel.orderFrontRegardless()
    }

    /// 지난번에 두고 간 자리로. 없거나 지금 어느 화면에도 없으면 기본 자리.
    ///
    /// **화면 밖 좌표를 그대로 복원하면 안 된다** — 모니터를 떼면 그 자리는 사라지고,
    /// 창은 멀쩡히 열려 있는데 아무 화면에도 없다. 그러면 앱이 안 뜬다고 보인다.
    private func restoreMascotOrigin(for panel: NSPanel) {
        // 되살릴 때도 화면 **전체** 기준이다. `visibleFrame` 으로 재면 Dock 위에
        // 둔 자리가 «없는 자리» 로 판정돼, 재시작할 때마다 기본 구석으로 튕긴다
        // (실측 2026-09-21: 저장값 {1804, 12} 이 버려지고 기본 자리로 갔다).
        let screens = NSScreen.screens.map(\.frame)
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let point = NSPointFromString(saved)
            let center = CGPoint(x: point.x + metrics.mascot / 2, y: point.y + metrics.mascot / 2)
            if Placement.screen(containing: center, in: screens) != nil {
                mascotOrigin = point
                updatePlacement()
                repositionToMascot()
                return
            }
        }

        // **마우스가 있는 화면**에 둔다. `NSScreen.main` 은 지금 활성 창이 있는 화면이라
        // 모니터가 셋인 환경에서는 보고 있지 않은 쪽에 놓이기 쉽다(실측).
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let margin: CGFloat = 24
        let visible = screen.visibleFrame
        mascotOrigin = CGPoint(
            x: visible.maxX - metrics.mascot - margin,
            y: visible.minY + margin)
        updatePlacement()
        repositionToMascot()
    }

}
