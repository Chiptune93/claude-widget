import Foundation
import Testing
@testable import AskCore

@MainActor
struct SpoolWatcherTests {
    @Test func atomicWritesCoalesceAndStopIgnoresStaleCallbacks() async throws {
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var changes = 0
        // 복구 타이머도 `onChange` 를 부르므로 길게 둔다 — 여기서는 합치기만 본다.
        let watcher = SpoolWatcher(directory: root, recoveryInterval: 60, debounce: .milliseconds(40), onChange: { changes += 1 })
        watcher.start()
        #expect(watcher.state == .watching)
        #expect(try await eventually { changes >= 1 })
        changes = 0
        for index in 0..<12 { try Data("{}".utf8).write(to: root.appendingPathComponent("\(index).json"), options: .atomic) }
        #expect(try await eventually { changes >= 1 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(changes <= 3)
        watcher.stop()
        let stoppedChanges = changes
        try Data("{}".utf8).write(to: root.appendingPathComponent("later.json"), options: .atomic)
        try await Task.sleep(for: .milliseconds(250))
        #expect(watcher.state == .stopped)
        #expect(changes == stoppedChanges)
        watcher.start()
        #expect(watcher.state == .watching)
        #expect(try await eventually { changes > stoppedChanges })
        watcher.stop()
    }
    @Test func deletedDirectoryAndFailedWatchRecover() async throws {
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("occupied".utf8).write(to: root)
        var changes = 0
        let watcher = SpoolWatcher(directory: root, recoveryInterval: 0.1, debounce: .milliseconds(20), onChange: { changes += 1 })
        watcher.start()
        #expect(watcher.state == .recovering)
        try FileManager.default.removeItem(at: root)
        #expect(try await eventually { watcher.state == .watching && isDirectory(root) })
        try FileManager.default.removeItem(at: root)
        // 지운 직후에도 상태는 잠깐 `.watching` 이다 — 디렉터리가 다시 생길 때까지 본다.
        #expect(try await eventually { watcher.state == .watching && isDirectory(root) })
        let previous = changes
        try Data("{}".utf8).write(to: root.appendingPathComponent("new.json"), options: .atomic)
        #expect(try await eventually { changes > previous })
        watcher.stop()
    }
}

/// **고정 대기 대신 조건을 기다린다.** CI 러너는 느려서 70~250ms 안에 감시 이벤트가
/// 안 오는 일이 있었다(2026-09-25 · 09-29 macos 잡 실패). 늦게 오면 기다리고,
/// 끝내 안 오면 그때 실패한다.
@MainActor
private func eventually(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        if clock.now >= deadline { return false }
        try await Task.sleep(for: .milliseconds(10))
    }
    return true
}

private func isDirectory(_ url: URL) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
}
