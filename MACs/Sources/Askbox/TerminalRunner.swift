import Foundation
import AppKit
import AskCore

/// `ShellInvocation` 을 실제로 띄우는 자리. **규칙은 없다** — 무엇을 띄울지는
/// 백엔드가 정하고 여기는 실행만 한다.
enum TerminalRunner {

    /// GUI 앱의 PATH 에는 Homebrew 가 없다. 그래서 실행 파일을 한 번 찾아 기억한다
    /// — 회당 로그인 셸을 거치면 20~40ms 씩 붙는다.
    private static var resolved: [String: String?] = [:]
    private static let lock = NSLock()

    static func resolve(_ executable: String) -> String? {
        if executable.hasPrefix("/") {
            return FileManager.default.isExecutableFile(atPath: executable) ? executable : nil
        }
        lock.lock()
        defer { lock.unlock() }
        if let cached = resolved[executable] { return cached }

        let bundled = executable == "kitty" ? [
            "/Applications/kitty.app/Contents/MacOS/kitty",
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/kitty.app/Contents/MacOS/kitty").path,
        ] : []
        let candidates = bundled + ([
            "/opt/homebrew/bin/", "/usr/local/bin/", "/usr/bin/", "/bin/",
        ].map { $0 + executable })
        let found =
            candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            ?? loginShellLookup(executable)
        resolved[executable] = found
        return found
    }

    /// 로그인 셸에 한 번 묻는다. **출력에 rc 잡음이 섞이므로** 절대경로로 보이고
    /// 실제로 실행 가능한 줄만 고른다.
    private static func loginShellLookup(_ executable: String) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        guard let output = ProcessRunner.execute("/bin/sh", ["-c", "\(shell) -lc 'command -v \(executable)'"])
        else { return nil }
        return output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func resetResolutionCache() {
        lock.lock()
        defer { lock.unlock() }
        resolved.removeAll()
    }

    static func isAvailable(_ kind: TerminalBackendKind) -> Bool {
        TerminalDiscovery.isInstalled(kind,
            executableExists: { resolve($0) != nil },
            applicationExists: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
    }

    @discardableResult
    static func run(_ invocation: ShellInvocation) -> String? {
        guard let path = resolve(invocation.executable) else { return nil }
        return ProcessRunner.execute(path, invocation.arguments)
    }
}
