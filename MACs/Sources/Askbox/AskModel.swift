import Foundation
import Observation
import AskCore

/// Notification 신호로 해당 터미널을 우선 읽고, 질문과 응답은 터미널에 남긴다.
@MainActor
@Observable
final class AskModel {

    private(set) var queue = AskQueue()

    /// 켜 둔 터미널 중 말썽인 것들. **말하지 않으면 사용자는 위젯이 죽은 줄도 모른다.**
    private(set) var troubles: [BackendTrouble] = []

    /// 사용자가 「확인」 을 누른 것들. **한 번 보고 나면 자리를 비켜 준다** —
    /// 고장은 오래 가는데 안내가 영구히 떠 있으면 위젯이 그만큼 계속 가려진다.
    /// 상태 자체는 설정 화면에 남으므로 사실이 사라지지는 않는다.
    private var dismissedTroubles: Set<TerminalBackendKind> = []

    /// 화면에 띄울 것 — 아직 확인하지 않은 말썽.
    var visibleTroubles: [BackendTrouble] {
        troubles.filter { !dismissedTroubles.contains($0.kind) }
    }

    func dismissTrouble(_ kind: TerminalBackendKind) { dismissedTroubles.insert(kind) }

    /// **앱이 꺼져 있던 동안 지나간 것들.** 폴링은 그 구간에 아예 돌지 않아,
    /// 훅이 남긴 기록이 유일한 단서다. 한 번 보여 주고 치운다.
    private(set) var missed: [SpoolRecord] = []
    private(set) var recordError: String?
    private(set) var actionError: String?
    private(set) var lastSuccessfulScan: Date?
    private(set) var lastHookReceived: Date?
    private(set) var watcherState: SpoolWatcher.State = .stopped
    private(set) var lastCaptureFailure: Date?
    private(set) var lastScanMilliseconds: Double?
    private(set) var lastScanPaneCount = 0
    private(set) var scanCount = 0
    private(set) var backendHealth: [TerminalBackendKind: BackendHealth] = [:]

    private let store: SettingsStore
    private var timer: Timer?
    private var timerGeneration = 0
    private var watcher: SpoolWatcher?
    private var schedule = CaptureSchedule()
    private var isRunning = false
    private var startedAt = Date()
    private var startupSpool: [SpoolStore.Claimed] = []
    /// 지금 훑고 있는 터미널들. **터미널마다 따로 잠근다** — 하나로 묶으면
    /// 느린 터미널이 빠른 터미널의 차례까지 막는다(실측: 2.6초 → 8.9초).
    private var scanning: Set<TerminalBackendKind> = []
    private var observedBackends: Set<TerminalBackendKind> = []
    private var healthyBackends: Set<TerminalBackendKind> = []
    private var scanGeneration = ScanGeneration()
    private var inFlight: Set<String> = []
    private var sendTasks: [String: Task<Void, Never>] = [:]
    var isSending: Bool {
        !inFlight.isEmpty || queue.front.map { queue.isTransitioning($0.id) } == true
    }
    private var didConsumeSpool = false

    init(store: SettingsStore) { self.store = store }

    var state: WidgetState { WidgetState.of(waiting: queue.items.count) }

    /// 켜 둔 터미널들. 순서를 고정해 매번 같은 차례로 훑는다.
    var backends: [TerminalBackendKind] {
        TerminalBackendKind.allCases.filter(store.settings.backends.contains)
    }

    /// 지금 보여 주는 물음에 답하면 그 터미널 창이 앞으로 나오는가.
    /// **카드마다 다르다** — 터미널을 여럿 보고 있으면 출처에 따라 갈린다.
    var sendStealsFocus: Bool { queue.front?.backend.rules.stealsFocusOnSend ?? false }

    // MARK: - 생명주기

    func start() {
        guard !isRunning else { return }
        isRunning = true
        startedAt = Date()
        schedule = CaptureSchedule()
        let watcher = SpoolWatcher(directory: AppFiles.spool, onChange: { [weak self] in
            guard let self, self.isRunning else { return }
            self.receiveSignals(now: Date())
            self.refresh()
        }, onState: { [weak self] state in self?.watcherState = state })
        self.watcher = watcher
        watcher.start()
        receiveSignals(now: Date())
        restartTimer()
    }

    /// 설정이 바뀌면 보던 것을 버리고 다시 본다 — 터미널이 다르면 페인 번호 체계도
    /// 다르다. 섞이면 엉뚱한 곳에 키가 간다.
    func settingsChanged() {
        scanGeneration.invalidate()
        queue = AskQueue()
        schedule = CaptureSchedule()
        troubles = []
        scanning.removeAll()
        sendTasks.values.forEach { $0.cancel() }
        sendTasks.removeAll()
        observedBackends.removeAll()
        healthyBackends.removeAll()
        actionError = nil
        restartTimer()
    }

    func stop() {
        isRunning = false
        watcher?.stop()
        watcher = nil
        timerGeneration += 1
        scanGeneration.invalidate()
        scanning.removeAll()
        timer?.invalidate()
        timer = nil
        sendTasks.values.forEach { $0.cancel() }
        sendTasks.removeAll()
    }

    private func restartTimer() {
        timer?.invalidate()
        timerGeneration += 1
        refresh()
    }

    private func armNextRefresh() {
        timer?.invalidate()
        timer = nil
        timerGeneration += 1
        guard isRunning else { return }
        let now = Date().timeIntervalSince1970
        let deadlines = backends.compactMap { kind in
            schedule.deadline(for: kind,
                waiting: Set(queue.items.filter { $0.backend == kind }.map(\.pane.id)),
                busy: scanning.contains(kind), now: now, interval: store.settings.pollInterval)
        } + [queue.transitionDeadline?.timeIntervalSince1970].compactMap { $0 }
        let deadline = deadlines.min()
        guard let deadline else { return }
        let generation = timerGeneration
        let timer = Timer(timeInterval: max(0.01, deadline - now), repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning, self.timerGeneration == generation else { return }
                self.refresh()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: - 읽기

    private func receiveSignals(now: Date) {
        let claimed = SpoolStore.claim(excluding: Set(startupSpool.map(\.url)))
        if !claimed.isEmpty { lastHookReceived = now }
        for item in claimed {
            schedule.signal(item.record, backends: backends, now: now.timeIntervalSince1970)
        }
        let beforeStart = claimed.filter { !didConsumeSpool && $0.record.at < startedAt }
        startupSpool.append(contentsOf: beforeStart)
        let retained = Set(beforeStart.map(\.url))
        SpoolStore.finish(claimed.filter { !retained.contains($0.url) })
    }

    private func refresh() {
        guard isRunning else { return }
        let now = Date()
        let transitioning = queue.items.filter { queue.isTransitioning($0.id) }
        if !queue.expireTransitions(at: now).isEmpty {
            actionError = "응답 완료를 확인하지 못했습니다. 선택 내용을 확인한 뒤 다시 시도하세요."
        }
        for request in transitioning where !queue.isTransitioning(request.id) {
            schedule.finishForm(backend: request.backend, pane: request.pane.id,
                                finalCaptureAt: now.timeIntervalSince1970)
        }
        for kind in backends {
            let waiting = Set(queue.items.filter { $0.backend == kind }.map(\.pane.id))
            guard let scope = schedule.next(for: kind, waiting: waiting,
                busy: scanning.contains(kind), now: now.timeIntervalSince1970,
                interval: store.settings.pollInterval) else { continue }
            scanning.insert(kind)
            let generation = scanGeneration.value
            Task.detached(priority: .utility) {
                let started = ProcessInfo.processInfo.systemUptime
                let available = TerminalRunner.isAvailable(kind)
                let result = available
                    ? Self.scanResult(kind, scope: scope)
                    : ScanResult(reachable: false, panes: [], requests: [])
                let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1000
                await MainActor.run {
                    guard self.isRunning, self.scanGeneration.accepts(
                        generation, enabled: self.backends.contains(kind)) else { return }
                    self.scanning.remove(kind)
                    self.lastScanMilliseconds = elapsed
                    self.lastScanPaneCount = result.panes.count
                    self.scanCount += 1
                    self.apply(kind: kind, available: available, result: result, captureStarted: now)
                    if scope == .all {
                        self.observedBackends.insert(kind)
                        if available && result.reachable && result.failedPaneIDs.isEmpty {
                            self.healthyBackends.insert(kind)
                        } else {
                            self.healthyBackends.remove(kind)
                        }
                    }
                    let enabled = Set(self.backends)
                    if self.scanning.isEmpty,
                       self.observedBackends.isSuperset(of: enabled),
                       self.healthyBackends.isSuperset(of: enabled) {
                        self.consumeSpoolOnce(livePanes: self.queue.items)
                    }
                    // 스캔 중 들어온 신호는 예약된 채 남고 완료 직후 처리된다.
                    self.refresh()
                }
            }
        }
        armNextRefresh()
    }

    private func apply(kind: TerminalBackendKind, available: Bool, result: ScanResult, captureStarted: Date) {
        troubles.removeAll { $0.kind == kind }
        backendHealth[kind] = !available ? .missing : !result.reachable ? .unreachable
            : !result.failedPaneIDs.isEmpty ? .captureFailed : .ok
        if !available || !result.reachable || !result.failedPaneIDs.isEmpty { lastCaptureFailure = Date() }
        if !available {
            troubles.append(BackendTrouble(kind: kind, health: .missing))
        } else if !result.reachable {
            troubles.append(BackendTrouble(kind: kind, health: .unreachable))
        } else if !result.failedPaneIDs.isEmpty {
            troubles.append(BackendTrouble(kind: kind, health: .captureFailed))
        } else {
            // 나았으면 확인 기록도 지운다 — 다시 고장 나면 **다시 말해야 한다.**
            dismissedTroubles.remove(kind)
            lastSuccessfulScan = Date()
        }
        // 순서를 고정해 안내가 실행마다 자리를 바꾸지 않게 한다.
        troubles.sort { lhs, rhs in
            let order = TerminalBackendKind.allCases
            return order.firstIndex(of: lhs.kind)! < order.firstIndex(of: rhs.kind)!
        }

        // **못 붙었으면 그 터미널의 카드를 지우지 않는다.** 빈 관측으로 처리하면
        // 답해야 할 물음이 화면에서 사라진다.
        guard result.reachable else { return }
        let transitioning = queue.items.filter { queue.isTransitioning($0.id) }
        let stale = queue.awaitingFreshCapture(since: captureStarted)
        let sendingForms = inFlight.union(stale)
        let observed = result.requests.filter { !stale.contains($0.id) }
        queue.observe(ScanSafety.merged(previous: queue.items,
            observed: observed, failedPaneIDs: result.failedPaneIDs,
            backend: kind, observedPaneIDs: result.observedPaneIDs), from: kind, holding: sendingForms)
        for request in transitioning where !queue.isTransitioning(request.id) {
            schedule.finishForm(backend: request.backend, pane: request.pane.id)
        }
    }


    /// 지금 당장 한 바퀴 다시 — 보낸 것을 취소했을 때 화면을 맞춘다.
    private func rescan() {
        scanGeneration.invalidate()
        scanning.removeAll()
        observedBackends.removeAll()
        healthyBackends.removeAll()
        schedule = CaptureSchedule()
        refresh()
    }

    nonisolated static func scan(_ kind: TerminalBackendKind) -> [AskRequest] {
        scanResult(kind).requests
    }

    /// 한 바퀴의 결과.
    struct ScanResult: Sendable {
        let reachable: Bool
        let panes: [TerminalPane]
        let requests: [AskRequest]
        var failedPaneIDs: Set<String> = []
        var observedPaneIDs: Set<String>? = nil
    }

    /// 한 바퀴의 결과 전부. **페인 목록도 함께 돌려준다** — 부르는 쪽이 개수를 알려고
    /// `listPanes` 를 또 부르면 느린 백엔드에서 대기가 두 배가 된다
    /// (실측 2026-09-21: Terminal.app 진단이 10.3초 걸렸다. 5초 타임아웃 × 2).
    nonisolated static func scanResult(
        _ kind: TerminalBackendKind, scope: CaptureSchedule.Scope = .all
    ) -> ScanResult {
        let rules = kind.rules
        guard let listing = TerminalRunner.run(rules.listPanes()) else {
            return ScanResult(reachable: false, panes: [], requests: [])
        }
        let targetIDs: Set<String>?
        if case .panes(let ids) = scope { targetIDs = ids } else { targetIDs = nil }
        let panes = rules.parsePanes(listing).filter { pane in
            targetIDs.map { $0.contains(pane.id) } ?? true
        }
        guard !panes.isEmpty else {
            return ScanResult(reachable: true, panes: [], requests: [], observedPaneIDs: targetIDs)
        }

        let screens = captureScreens(of: panes, rules: rules)
        let requests = panes.compactMap { pane -> AskRequest? in
            guard let screen = screens[pane.id],
                  let prompt = PromptParse.parse(screen: screen)
            else { return nil }
            return AskRequest(backend: kind, pane: pane, prompt: prompt)
        }
        let failures = Set(panes.map(\.id)).subtracting(screens.keys)
        return ScanResult(reachable: true, panes: panes, requests: requests,
                          failedPaneIDs: failures, observedPaneIDs: targetIDs)
    }

    /// 화면을 모아 온다. **묶을 수 있으면 한 번에** — 프로세스를 띄우는 비용이
    /// 캡처 자체보다 30배 크다(실측: 75ms vs 2.5ms). 페인 12개면 930ms 대 81ms 다.
    ///
    /// 마커는 실행할 때마다 새로 만든다. 고정 문자열을 쓰면 **그 문자열이 어느
    /// 페인 화면에 떠 있을 때** 경계를 잘못 잡는다.
    nonisolated private static func captureScreens(
        of panes: [TerminalPane], rules: any TerminalBackendRules.Type
    ) -> [String: String] {
        let marker = "\u{1E}\(UUID().uuidString)\u{1E}"
        if let batch = rules.captureAll(panes: panes.map(\.id), marker: marker),
           let output = TerminalRunner.run(batch) {
            let captures = rules.parseCaptures(output, marker: marker)
            if !captures.isEmpty { return captures }
        }
        // 묶지 못하는 백엔드(AppleScript 계열)는 하나씩.
        return panes.reduce(into: [:]) { result, pane in
            result[pane.id] = TerminalRunner.run(rules.capture(pane: pane.id))
        }
    }

    // MARK: - 꺼져 있던 동안

    /// 시작 전에 남은 기록만 최초 전체 스캔과 대조한다.
    /// 저장 실패 시 점유 파일을 남겨 다음 정상 스캔에서 재시도한다.
    private func consumeSpoolOnce(livePanes requests: [AskRequest]) {
        let live = Set(requests.map(\.pane.id))
        let claimed = startupSpool
        let records = Spool.missed(claimed.map(\.record), livePanes: live)
        guard !didConsumeSpool else {
            SpoolStore.finish(claimed)
            startupSpool = []
            return
        }
        guard !records.isEmpty else {
            SpoolStore.finish(claimed)
            startupSpool = []
            didConsumeSpool = true
            return
        }

        // 저장된 파일만 지운다. 저장 실패 시 미처리 파일은 다음 스캔에서 복구한다.
        var processed: [SpoolStore.Claimed] = []
        for item in claimed {
            let record = item.record
            guard records.contains(record) else {
                processed.append(item)
                continue
            }
            guard HistoryStore.append(
                ActivityEntry(
                    at: record.at,
                    kind: record.isPermissionPrompt ? .missed : .idle,
                    pane: record.pane, place: record.displayName,
                    question: record.message, choice: nil)) else {
                SpoolStore.finish(processed)
                let finished = Set(processed.map(\.url))
                startupSpool.removeAll { finished.contains($0.url) }
                recordError = "기록을 저장하지 못했습니다. 저장 위치의 권한을 확인하세요."
                return
            }
            processed.append(item)
        }
        SpoolStore.finish(processed)
        startupSpool = []
        didConsumeSpool = true
        recordError = nil
        // **안내로 띄우는 것은 승인 대기뿐.** 유휴까지 세면 숫자가 부풀어
        // 정작 결재가 필요했던 건이 묻힌다.
        missed = Spool.blocking(records)
    }

    /// 사용자가 확인했다.
    func dismissMissed() { missed = [] }

    // MARK: - 답하기

    /// **보내기 직전에 화면을 한 번 더 본다.**
    ///
    /// 카드가 뜬 뒤 사용자가 터미널에서 먼저 답할 수 있다(그쪽이 더 빠를 때가 많다).
    /// 그 사이에 카드를 누르면 키가 **다음 프롬프트**에 꽂혀, 보지도 않은 것을
    /// 승인하게 된다. 캡처 한 번(≈75ms)이면 막을 수 있는 사고다.
    /// 글자로 답한다. **보내기 직전 재확인은 번호 답하기와 같다** —
    /// 그사이 사용자가 터미널에서 먼저 답했을 수 있다.
    func answer(_ request: AskRequest, option: PromptParse.Option, text: String) {
        answer(request, option: option, text: text as String?)
    }

    func answer(_ request: AskRequest, option: PromptParse.Option) {
        answer(request, option: option, text: nil)
    }

    private func answer(_ request: AskRequest, option: PromptParse.Option, text: String?) {
        perform(request, action: .select(option.number, text),
                choice: ActivityEntry.recordedChoice(option: option.number, typedText: text),
                success: .answered)
    }

    /// 여러 개를 고르는 문항. 체크를 맞추고 넘어간다 — 재확인 절차는 같다.
    func answer(_ request: AskRequest, checked: Set<Int>) {
        perform(request, action: .check(checked),
                choice: ActivityEntry.recordedChoice(checked: checked),
                success: .answered)
    }

    func cancel(_ request: AskRequest) {
        perform(request, action: .cancel, choice: nil, success: .cancelled)
    }

    private func perform(_ request: AskRequest, action: AnswerFlow.Action,
                         choice: String?, success: ActivityEntry.Kind) {
        guard queue.containsCurrent(request) else { return }
        guard inFlight.insert(request.id).inserted else { return }
        actionError = nil
        let generation = scanGeneration.value
        sendTasks[request.id] = Task.detached(priority: .userInitiated) {
            let result = await AnswerFlow.perform(request, action: action) {
                TerminalRunner.run($0)
            }
            await MainActor.run {
                self.inFlight.remove(request.id)
                self.sendTasks.removeValue(forKey: request.id)
                let current = self.scanGeneration.accepts(generation,
                    enabled: self.backends.contains(request.backend))
                let kind: ActivityEntry.Kind
                switch result {
                case .sent:
                    kind = success
                    if current && self.queue.containsCurrent(request) {
                        self.queue.didSendAnswer(request)
                        self.actionError = nil
                        if self.queue.isTransitioning(request.id) {
                            self.schedule.followForm(backend: request.backend, pane: request.pane.id,
                                now: Date().timeIntervalSince1970)
                        } else {
                            self.schedule.signal(backend: request.backend, pane: request.pane.id,
                                now: Date().timeIntervalSince1970)
                        }
                    }
                case .changed:
                    kind = .changed
                    if current { self.rescan() }
                case .failed:
                    kind = .failed
                    if current {
                        self.actionError = "입력을 끝까지 보내지 못했습니다. 터미널 상태를 확인한 뒤 다시 선택하세요."
                        self.rescan()
                    }
                }
                if !HistoryStore.append(ActivityEntry(
                    at: Date(), kind: kind, pane: request.pane.id,
                    place: request.pane.displayName, question: request.prompt.question,
                    choice: kind == success ? choice : nil)) {
                    self.recordError = "기록을 저장하지 못했습니다. 저장 위치의 권한을 확인하세요."
                } else {
                    self.recordError = nil
                }
                self.refresh()
            }
        }
    }
}

/// 말썽인 터미널 하나.
struct BackendTrouble: Identifiable, Equatable {
    let kind: TerminalBackendKind
    let health: BackendHealth
    var id: String { kind.rawValue }
}
