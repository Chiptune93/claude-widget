import Foundation

/// 훅은 읽을 위치만 알려준다. 질문과 선택지는 항상 터미널 화면에서 읽는다.
public struct CaptureSchedule: Sendable {
    public enum Scope: Equatable, Sendable { case all; case panes(Set<String>) }
    public static let fallbackInterval: TimeInterval = 15
    private struct Target: Hashable, Sendable {
        let backend: TerminalBackendKind
        let pane: String?
    }
    private struct Retry: Sendable {
        var remaining = 4
        var due: TimeInterval
        var interval: TimeInterval? = nil
    }
    private var retries: [Target: Retry] = [:]
    private var lastFull: [TerminalBackendKind: TimeInterval] = [:]
    private var lastPaneScan: [Target: TimeInterval] = [:]
    public init() {}

    public mutating func signal(backend: TerminalBackendKind, pane: String?, now: TimeInterval) {
        retries[Target(backend: backend, pane: pane)] = Retry(due: now)
    }

    public mutating func followForm(backend: TerminalBackendKind, pane: String, now: TimeInterval) {
        retries[Target(backend: backend, pane: pane)] = Retry(remaining: 10, due: now + 0.2, interval: 0.2)
    }

    public mutating func finishForm(backend: TerminalBackendKind, pane: String,
                                    finalCaptureAt now: TimeInterval? = nil) {
        let target = Target(backend: backend, pane: pane)
        if retries[target]?.interval != nil {
            retries[target] = now.map { Retry(remaining: 1, due: $0) }
        }
    }

    public mutating func signal(_ record: SpoolRecord, backends: [TerminalBackendKind], now: TimeInterval) {
        let timestamp = record.at.timeIntervalSince1970
        guard Self.needsCapture(record.kind), timestamp.isFinite, timestamp <= now + 5,
              now - timestamp < Spool.maxAge else { return }
        if record.pane.range(of: "^%[0-9]+$", options: .regularExpression) != nil,
           backends.contains(.tmux) {
            signal(backend: .tmux, pane: record.pane, now: now)
        } else {
            for backend in backends { signal(backend: backend, pane: nil, now: now) }
        }
    }

    public static func needsCapture(_ kind: String?) -> Bool {
        guard let kind else { return true }
        return ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog",
                "agent_needs_input", "worker_permission_prompt"].contains(kind)
    }

    public func deadline(for backend: TerminalBackendKind, waiting: Set<String>, busy: Bool,
                         now: TimeInterval, interval: TimeInterval) -> TimeInterval? {
        guard !busy else { return nil }
        var deadlines = [lastFull[backend].map { $0 + Self.fallbackInterval } ?? now]
        deadlines += retries.filter { $0.key.backend == backend }.values.map(\.due)
        for pane in waiting {
            let previous = max(lastFull[backend] ?? now,
                lastPaneScan[Target(backend: backend, pane: pane)] ?? -.infinity)
            deadlines.append(previous + AskSettings.clamp(interval))
        }
        return max(now, deadlines.min() ?? now)
    }

    /// busy 동안에는 예약을 소비하지 않는다. 렌더보다 먼저 온 신호도 제한 횟수만큼 재시도한다.
    public mutating func next(for backend: TerminalBackendKind, waiting: Set<String>, busy: Bool,
                              now: TimeInterval, interval: TimeInterval) -> Scope? {
        guard !busy else { return nil }
        let interval = AskSettings.clamp(interval)
        let retryInterval = min(3, interval)
        let due = retries.filter { $0.key.backend == backend && $0.value.due <= now }
        let fullDue = lastFull[backend].map { now - $0 >= Self.fallbackInterval } ?? true
        let waitingDue = Set(waiting.filter { pane in
            let previous = max(lastFull[backend] ?? -.infinity,
                lastPaneScan[Target(backend: backend, pane: pane)] ?? -.infinity)
            return now - previous >= interval
        })
        guard fullDue || !due.isEmpty || !waitingDue.isEmpty else { return nil }
        let scope: Scope
        if fullDue || due.keys.contains(where: { $0.pane == nil }) {
            scope = .all
            lastFull[backend] = now
        } else {
            scope = .panes(Set(due.keys.compactMap(\.pane)).union(waitingDue))
        }
        if case .panes(let panes) = scope {
            for pane in panes { lastPaneScan[Target(backend: backend, pane: pane)] = now }
        }
        lastPaneScan = lastPaneScan.filter { now - $0.value < 60 }
        for (target, var retry) in due {
            retry.remaining -= 1
            retry.due = now + (retry.interval ?? retryInterval)
            retries[target] = retry.remaining > 0 ? retry : nil
        }
        return scope
    }
}
