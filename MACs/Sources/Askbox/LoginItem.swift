import Foundation
import AppKit
import ServiceManagement

/// 로그인할 때 저절로 뜨게 한다.
///
/// `SMAppService.mainApp` 은 **번들 안에서 돌 때만** 말을 듣는다 — `.build` 의
/// 맨 실행 파일로 띄우면 `.notFound` 가 나온다. 그래서 설정 화면은 «켜기/끄기» 가
/// 아니라 **지금 상태 그대로**를 보여주고, 무엇을 해야 하는지 말한다.
///
/// **`SMAppService.mainApp` 은 이 기기에서 `.notFound` 다** (실측 2026-09-21):
/// 그 API 는 앱이 `/Applications` 에 있을 것을 전제하는데, 이 앱은 형제 앱들과 같이
/// `~/Applications` 에 산다. 그래서 번들 안에 LaunchAgent 를 실어
/// `SMAppService.agent` 로 등록한다 — 같은 공식 API 계열이고, 시스템 설정의
/// 「로그인 항목」에도 그대로 뜬다(사용자가 끌 화면이 있다는 뜻이다).
///
/// `~/Library/LaunchAgents` 에 plist 를 **손으로 까는** 옛 방식은 쓰지 않는다 —
/// 앱을 지워도 등록이 남는다.
@MainActor
enum LoginItem {

    enum State: Equatable {
        /// 등록돼 있다 — 다음 로그인부터 저절로 뜬다.
        case enabled
        /// 등록되지 않았다.
        case disabled
        /// 등록은 했지만 **사용자가 시스템 설정에서 허용해야 한다.**
        case needsApproval
        /// 등록은 있는데 **다른 자리의 앱**을 가리킨다 — 앱을 옮긴 흔적.
        case stale
        /// 번들 밖에서 돌고 있다 — 등록 자체가 불가능하다.
        case unavailable

        var summary: String {
            switch self {
            case .enabled: return "로그인하면 저절로 뜹니다"
            case .disabled: return "지금은 저절로 뜨지 않습니다"
            case .needsApproval: return "시스템 설정에서 허용해야 켜집니다"
            case .stale: return "다른 자리의 앱이 등록돼 있습니다 — 다시 켜 주세요"
            case .unavailable: return "설치된 앱에서만 켤 수 있습니다"
            }
        }
    }

    /// 진단용 — 어디서 돌고 있는지, 시스템이 뭐라고 하는지.
    static var bundleDescription: String {
        let raw: String
        switch service?.status ?? .notFound {
        case .notRegistered: raw = "notRegistered"
        case .enabled: raw = "enabled"
        case .requiresApproval: raw = "requiresApproval"
        case .notFound: raw = "notFound"
        @unknown default: raw = "unknown"
        }
        return """
            \(Bundle.main.bundlePath)
            방식: \(mechanism)  (SMAppService=\(raw))
            실행파일: \(executablePath ?? "없음")
            """
    }

    /// 번들에 실은 LaunchAgent. 파일 이름이 곧 열쇠다.
    private static let agentPlist = "io.github.chiptune93.askbox.login.plist"

    /// 이 기기에서 실제로 쓸 수 있는 서비스.
    ///
    /// `mainApp` 을 먼저 본다 — 나중에 앱이 `/Applications` 로 옮겨가면 그쪽이
    /// 더 단순한 경로다. 없으면 번들 agent 로 내려간다.
    private static var service: SMAppService? {
        // **한 번 LaunchAgent 로 등록했으면 계속 그 길로 간다.**
        //
        // 등록 직후 `SMAppService.mainApp.status` 가 `notFound` → `enabled` 로 바뀐다
        // (실측). 그 값만 보고 경로를 정하면, 켤 때는 LaunchAgent 로 켜고 끌 때는
        // SMAppService 로 끄려 들어 «Requestor lacks required entitlement» 로 실패한다
        // — 사용자는 끈 줄 알지만 다음 로그인에 또 뜬다.
        if FileManager.default.fileExists(atPath: UserLaunchAgent.plistURL.path) {
            return nil
        }
        let main = SMAppService.mainApp
        if main.status != .notFound { return main }
        let agent = SMAppService.agent(plistName: agentPlist)
        return agent.status == .notFound ? nil : agent
    }

    /// 지금 도는 이 앱의 실행 파일. LaunchAgent 가 가리킬 자리다.
    private static var executablePath: String? {
        Bundle.main.executableURL?.resolvingSymlinksInPath().path
    }

    static var state: State {
        // **번들 식별자만으로 가린다.** 경로 끝이 `.app` 인지로 보면 안 된다 —
        // 실행 파일을 직접 부르면 `Bundle.main` 이 `.app` 을 가리키는지
        // `Contents/MacOS` 를 가리키는지가 실행 방식에 따라 갈린다.
        // 최종 판정은 어차피 `SMAppService` 가 `.notFound` 로 돌려준다.
        guard Bundle.main.bundleIdentifier != nil, let executable = executablePath
        else { return .unavailable }

        // LaunchAgent 가 깔려 있으면 **그것이 정본이다.** SMAppService 의 상태는
        // 등록 전후로 흔들려서(notFound → enabled → notRegistered) 기준이 못 된다.
        if UserLaunchAgent.isRegistered(for: executable) { return .enabled }
        if UserLaunchAgent.isStale(for: executable) { return .stale }

        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .needsApproval
        default: return .disabled
        }
    }

    /// 어느 길로 등록돼 있는지.
    ///
    /// **API 에 되묻지 않고 실제 등록이 있는 자리를 본다.** `service` 는 계산
    /// 프로퍼티라 부를 때마다 시스템에 다시 묻는데, 등록 직후에는 그 답이 바뀐다 —
    /// 한 문장 안에서 두 번 부르면 앞뒤가 어긋난 보고가 나온다 (실측: 같은 줄에
    /// 「방식: SMAppService」와 「SMAppService=notFound」가 함께 찍혔다).
    static var mechanism: String {
        guard let executable = executablePath else { return "없음" }
        if UserLaunchAgent.isRegistered(for: executable) { return "사용자 LaunchAgent" }
        return FileManager.default.fileExists(atPath: UserLaunchAgent.plistURL.path)
            ? "사용자 LaunchAgent" : "SMAppService"
    }

    /// 켜거나 끈다. **실패를 삼키지 않는다** — 화면이 이유를 말해야 한다.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> String? {
        guard let executable = executablePath else {
            return "설치된 앱에서 실행할 때만 켤 수 있습니다"
        }

        if enabled {
            // 이미 LaunchAgent 로 걸려 있으면 그 길을 유지한다 — 경로만 새로 맞춘다.
            if FileManager.default.fileExists(atPath: UserLaunchAgent.plistURL.path) {
                return UserLaunchAgent.enable(executable: executable)
            }
            // **상태를 묻지 않고 그냥 해 본다.** SMAppService 의 status 는 이 앱에서
            // 믿을 수 없다 — `notRegistered` 라고 해놓고 `register()` 는
            // «Operation not permitted» 로 떨어진다 (실측 2026-09-21). 되는 환경이면
            // 이쪽이 더 단순하므로 먼저 시도하고, 안 되면 조용히 내려간다.
            do {
                try SMAppService.mainApp.register()
                return nil
            } catch {
                return UserLaunchAgent.enable(executable: executable)
            }
        }

        // 끌 때는 **양쪽 다** 치운다 — 한쪽만 지우면 남은 쪽이 다음 로그인에 앱을 띄운다.
        let failure = FileManager.default.fileExists(atPath: UserLaunchAgent.plistURL.path)
            ? UserLaunchAgent.disable() : nil
        if SMAppService.mainApp.status == .enabled {
            try? SMAppService.mainApp.unregister()
        }
        return failure
    }

    /// 시스템 설정의 「로그인 항목」 화면을 연다. `needsApproval` 일 때 갈 곳이다.
    static func openSystemSettings() {
        let url = URL(
            string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }
}
