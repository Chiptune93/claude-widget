import Foundation
import AskCore

/// 앱 자료가 사는 자리.
enum AppFiles {
    static var root: URL { SettingsStore.root }
    /// 훅이 떨구는 곳. `hook/askbox-hook.sh` 와 같은 경로여야 한다.
    static var spool: URL { root.appendingPathComponent("pending", isDirectory: true) }
    static var history: URL { root.appendingPathComponent("history.jsonl") }
}

/// 훅이 남긴 기록을 읽고 **치운다.**
///
/// 읽기만 하고 두면 다음 실행에서 같은 것을 또 「놓쳤다」 고 알린다 — 한 번 본 것은
/// 지워야 신호가 신호로 남는다.
enum SpoolStore {
    typealias Claimed = ClaimedSpoolRecord

    /// 같은 디렉터리 안에서 이름을 바꿔 훅이 새로 쓰는 파일과 분리한다.
    /// 이전 실행 중 중단된 .claimed 파일도 다시 처리한다.
    static func claim(excluding: Set<URL> = []) -> [Claimed] {
        SpoolClaimStore.claim(in: AppFiles.spool, excluding: excluding)
    }

    static func finish(_ claimed: [Claimed]) {
        SpoolClaimStore.finish(claimed)
    }
}

/// 무엇을 언제 했는지 남긴다. **덧붙이기만 한다** — 한 줄이 깨져도 나머지는 산다.
enum HistoryStore {

    /// 파일이 끝없이 자라지 않게. 8천 줄이면 넉넉히 몇 달치다.
    private static let maxLines = 8000

    @discardableResult
    static func append(_ entry: ActivityEntry) -> Bool {
        let line = ActivityEntry.line(for: entry)
        guard !line.isEmpty else { return false }
        do {
            try FileManager.default.createDirectory(
                at: AppFiles.root, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                  ofItemAtPath: AppFiles.root.path)

            if !FileManager.default.fileExists(atPath: AppFiles.history.path) {
                guard FileManager.default.createFile(atPath: AppFiles.history.path,
                    contents: nil, attributes: [.posixPermissions: 0o600]) else { return false }
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                  ofItemAtPath: AppFiles.history.path)
            let handle = try FileHandle(forWritingTo: AppFiles.history)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
            trimIfNeeded()
            return true
        } catch {
            return false
        }
    }

    static func recent(limit: Int = 8) -> [ActivityEntry] {
        guard let text = try? String(contentsOf: AppFiles.history, encoding: .utf8)
        else { return [] }
        return ActivityEntry.recent(ActivityEntry.entries(fromLines: text), limit: limit)
    }

    /// 상한을 넘으면 앞을 잘라 낸다. 자주 할 일이 아니라 통째로 다시 쓴다.
    private static func trimIfNeeded() {
        guard let text = try? String(contentsOf: AppFiles.history, encoding: .utf8) else { return }
        var lines = text.components(separatedBy: "\n")
        guard lines.count > maxLines + 1000 else { return }
        lines = Array(lines.suffix(maxLines))
        try? lines.joined(separator: "\n").write(
            to: AppFiles.history, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                ofItemAtPath: AppFiles.history.path)
    }
}
