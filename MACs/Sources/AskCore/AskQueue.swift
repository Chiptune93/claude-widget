import Foundation

/// 지금 답을 기다리는 요청 하나.
public struct AskRequest: Equatable, Sendable, Identifiable {
    /// 어느 터미널에서 온 물음인가. **답을 그쪽으로 보내야 한다.**
    public let backend: TerminalBackendKind
    public let pane: TerminalPane
    public let prompt: PromptParse.Prompt

    /// **백엔드 + 페인이 정체성이다.**
    ///
    /// 페인 번호는 터미널마다 따로 매겨져서 tmux 의 `%1` 과 kitty 의 `1` 이 겹칠 수 있다.
    /// 페인 번호만으로 가르면 서로 다른 물음이 같은 것으로 묶이고, 한쪽에 답한 키가
    /// 다른 쪽 카드를 지운다.
    public var id: String {
        return "\(backend.rawValue):\(pane.id)"
    }

    public init(backend: TerminalBackendKind, pane: TerminalPane, prompt: PromptParse.Prompt) {
        self.backend = backend
        self.pane = pane
        self.prompt = prompt
    }
}

/// **기다리는 순서를 지키는 자리.**
///
/// 페인이 열 개 넘게 동시에 도는 것이 이 앱의 전제라, 둘이 한꺼번에 묻는 일은
/// 예외가 아니라 정상이다. 그때 나중 것이 앞 것을 덮으면 먼저 막힌 세션이
/// 조용히 계속 기다린다 — 그게 이 앱을 만드는 이유 자체를 무너뜨린다.
public struct AskQueue: Equatable, Sendable {

    /// 답을 보낸 뒤 이 시간 동안은 같은 페인의 관측을 믿지 않는다.
    ///
    /// 키를 보내도 claude 가 화면을 다시 그리기까지 시간이 걸려서, 그사이 폴링은
    /// **이미 답한 프롬프트**를 본다. 억제하지 않으면 답하자마자 같은 카드가 다시 뜬다.
    private static let settleWindow: TimeInterval = 2.0

    private var order: [String] = []
    private var byPane: [String: AskRequest] = [:]
    private var resolvedAt: [String: Date] = [:]
    private var transitions: [String: Date] = [:]
    private var captureAfter: [String: Date] = [:]

    public init() {}

    /// 기다리는 순서대로.
    public var items: [AskRequest] { order.compactMap { byPane[$0] } }

    /// 지금 펼쳐 보여줄 한 건 — 가장 오래 기다린 것.
    public var front: AskRequest? { items.first }

    /// 뒤에 몇 건 더 있는가.
    public var waitingCount: Int { max(0, items.count - 1) }

    /// 카드가 그려졌을 때의 요청만 받을 수 있다. 같은 페인에 다음 질문이 떠도
    /// 이전 카드의 클릭으로 새 질문에 입력하지 않는다.
    public func containsCurrent(_ request: AskRequest) -> Bool {
        transitions[request.id] == nil && byPane[request.id]?.prompt == request.prompt
    }

    public var transitionDeadline: Date? { transitions.values.min() }
    public func isTransitioning(_ id: String) -> Bool { transitions[id] != nil }

    /// 전송 전에 시작한 캡처는 해당 응답을 확정할 수 없다.
    public func awaitingFreshCapture(since started: Date) -> Set<String> {
        Set(captureAfter.filter { started <= $0.value }.keys)
    }

    /// 전송 성공은 답변 확정이 아니다. 모든 응답의 화면 변화를 확인한다.
    public mutating func didSendAnswer(_ request: AskRequest, at now: Date = Date()) {
        guard containsCurrent(request) else { return }
        transitions[request.id] = now.addingTimeInterval(Self.settleWindow)
        captureAfter[request.id] = now
    }

    @discardableResult
    public mutating func expireTransitions(at now: Date = Date()) -> Set<String> {
        let expired = Set(transitions.filter { $0.value <= now }.keys)
        transitions = transitions.filter { $0.value > now }
        return expired
    }

    /// 이번 관측으로 상태를 맞춘다.
    ///
    /// **관측에 없는 것은 사라진 것이다** — 사용자가 터미널에서 직접 답했거나
    /// 세션이 끝났다. 그 카드를 남겨 두면 없는 프롬프트에 키를 보내게 된다.
    /// **한 터미널의 관측만 반영한다.**
    ///
    /// 터미널이 여럿이면 각자 속도가 다르다. 한 바퀴를 모아서 한꺼번에 반영하면
    /// 느린 쪽이 끝날 때까지 빠른 쪽 물음도 뜨지 않는다 — 실측에서 2.6초가 8.9초가 됐다.
    /// 그래서 각 터미널이 자기 몫만 갈아 끼운다.
    public mutating func observe(
        _ observed: [AskRequest], from backend: TerminalBackendKind, at now: Date = Date(),
        holding: Set<String> = []
    ) {
        let others = items.filter { $0.backend != backend }
        observe(others + observed, at: now, holding: holding)
    }

    public mutating func observe(_ observed: [AskRequest], at now: Date = Date(),
                                 holding: Set<String> = []) {
        expireTransitions(at: now)
        for request in observed where captureAfter[request.id] != nil {
            if let previous = byPane[request.id],
               !previous.prompt.isSameQuestion(as: request.prompt) {
                transitions[request.id] = nil
                captureAfter[request.id] = nil
            }
        }
        // 전송 중 빈 프레임만 보존한다. 전송 후 정상 관측에서 사라지면 완료다.
        let seenIDs = Set(observed.map(\.id))
        let retained = items.filter {
            holding.contains($0.id) && !seenIDs.contains($0.id)
        }
        transitions = transitions.filter { seenIDs.contains($0.key) || holding.contains($0.key) }
        let live = (observed + retained).filter { request in
            guard let resolved = resolvedAt[request.id] else { return true }
            return now.timeIntervalSince(resolved) >= Self.settleWindow
        }
        let seen = Set(live.map(\.id))

        order = order.filter { seen.contains($0) }
        for request in live where !order.contains(request.id) {
            order.append(request.id)
        }
        byPane = Dictionary(uniqueKeysWithValues: live.map { ($0.id, $0) })
        captureAfter = captureAfter.filter { seen.contains($0.key) }

        // 억제 기록도 같이 늙힌다 — 두면 종일 쌓인다.
        resolvedAt = resolvedAt.filter { now.timeIntervalSince($0.value) < Self.settleWindow }
    }

    /// 답을 보냈다. **폴링을 기다리지 않고 지금 뺀다** — 카드가 남아 있으면
    /// 사용자가 한 번 더 누르고, 그 키는 다음 프롬프트에 꽂힌다.
    public mutating func resolve(id: String, at now: Date = Date()) {
        transitions[id] = nil
        captureAfter[id] = nil
        order.removeAll { $0 == id }
        byPane[id] = nil
        resolvedAt[id] = now
    }
}
