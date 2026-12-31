import Foundation

public struct ScanGeneration: Sendable {
    public private(set) var value = 0
    public init() {}
    public mutating func invalidate() { value += 1 }
    public func accepts(_ captured: Int, enabled: Bool) -> Bool {
        enabled && captured == value
    }
}

public enum ScanSafety {
    /// 캡처 실패 또는 이번 부분 스캔 밖의 페인은 유지한다. 읽은 화면이 비었으면 지운다.
    public static func merged(
        previous: [AskRequest], observed: [AskRequest],
        failedPaneIDs: Set<String>, backend: TerminalBackendKind,
        observedPaneIDs: Set<String>? = nil
    ) -> [AskRequest] {
        let preserved = previous.filter { request in
            request.backend == backend && (failedPaneIDs.contains(request.pane.id)
                || (observedPaneIDs.map { !$0.contains(request.pane.id) } ?? false))
        }
        return observed + preserved
    }
}
