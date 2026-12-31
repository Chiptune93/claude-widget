import Foundation

/// `SMAppService` 가 안 될 때 쓰는 **사용자 LaunchAgent**.
///
/// `SMAppService` 계열은 앱이 `/Applications` 에 있을 것을 전제한다 — 이 앱은
/// 형제 앱들과 같이 `~/Applications` 에 살아서 `mainApp` 도 번들 `agent` 도
/// `notFound` 가 나온다 (실측 2026-09-21, Apple Development 서명·번들 검증 통과 상태).
///
/// 그래서 `~/Library/LaunchAgents` 에 plist 를 깔고 `launchctl` 로 물린다.
/// macOS 13+ 에서는 이렇게 깐 것도 **시스템 설정 → 일반 → 로그인 항목** 의
/// 「백그라운드에서 허용」 에 뜬다 — 사용자가 끌 화면이 있다.
///
/// **대신 앱을 지워도 plist 가 남는다.** 그게 이 방식의 값이라, `make uninstall` 과
/// `--login-off` 가 반드시 이것을 지운다.
enum UserLaunchAgent {

    static let label = "io.github.chiptune93.askbox.login"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    /// 지금 등록돼 있는가. **plist 가 가리키는 앱이 지금 이 앱인지까지 본다** —
    /// 앱을 옮기면 등록은 남아 있지만 가리키는 곳이 없어, 「켜짐」 으로 보이면서
    /// 실제로는 안 뜨는 상태가 된다.
    static func isRegistered(for executable: String) -> Bool {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any],
              let arguments = plist["ProgramArguments"] as? [String]
        else { return false }
        return arguments.first == executable
    }

    /// plist 는 있는데 다른 앱을 가리킨다 — 옮겨 온 흔적.
    static func isStale(for executable: String) -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
            && !isRegistered(for: executable)
    }

    /// 켠다. **언제나 현재 경로로 다시 쓴다** — 옮겨 왔어도 이 한 번으로 맞는다.
    static func enable(executable: String) -> String? {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            // 사용자가 직접 종료했으면 그 뜻을 존중한다. 되살리지 않는다.
            "KeepAlive": false,
            "ProcessType": "Interactive",
        ]
        do {
            try FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
        } catch {
            return "설정 파일을 쓰지 못했습니다: \(error.localizedDescription)"
        }

        // 이미 물려 있으면 먼저 뗀다 — 경로가 바뀐 경우 새로 물려야 반영된다.
        _ = launchctl(["bootout", domain + "/" + label])
        let result = launchctl(["bootstrap", domain, plistURL.path])
        // 이미 물려 있었다는 뜻이면 실패로 보지 않는다.
        if let result, !result.isEmpty, !result.contains("already bootstrapped") {
            return "launchctl: \(result)"
        }
        return nil
    }

    static func disable() -> String? {
        _ = launchctl(["bootout", domain + "/" + label])
        guard FileManager.default.fileExists(atPath: plistURL.path) else { return nil }
        do {
            try FileManager.default.removeItem(at: plistURL)
        } catch {
            return "설정 파일을 지우지 못했습니다: \(error.localizedDescription)"
        }
        return nil
    }

    private static var domain: String { "gui/\(getuid())" }

    /// stderr 를 그대로 돌려준다 — `launchctl` 은 실패 이유를 거기에 쓴다.
    @discardableResult
    private static func launchctl(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return error.localizedDescription
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus != 0 else { return nil }
        let message = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return message.isEmpty ? "종료 코드 \(process.terminationStatus)" : message
    }
}
