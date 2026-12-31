import Testing
@testable import AskCore

struct CaptureScheduleTests {
    @Test func formFollowUpIsTargetedBoundedAndCanStopEarly() {
        var schedule = CaptureSchedule()
        _ = schedule.next(for: .tmux, waiting: [], busy: false, now: 0, interval: 10)
        schedule.followForm(backend: .tmux, pane: "%4", now: 1)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 1.1, interval: 10) == nil)
        for index in 1...10 {
            let now = 1 + Double(index) * 0.21
            #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: now, interval: 10) == .panes(["%4"]))
        }
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 4, interval: 10) == nil)
        schedule.followForm(backend: .tmux, pane: "%4", now: 5)
        schedule.finishForm(backend: .tmux, pane: "%4")
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 6, interval: 10) == nil)
        schedule.followForm(backend: .tmux, pane: "%4", now: 7)
        schedule.finishForm(backend: .tmux, pane: "%4", finalCaptureAt: 9)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 9, interval: 10) == .panes(["%4"]))
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 10, interval: 10) == nil)
    }
    @Test func idleUsesOnlyLowFrequencyFullScan() {
        var schedule = CaptureSchedule()
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 0, interval: 2) == .all)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 2, interval: 2) == nil)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 14, interval: 2) == nil)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 15, interval: 2) == .all)
    }
    @Test func signalDuringBusyScanIsRetainedAndRetried() {
        var schedule = CaptureSchedule()
        _ = schedule.next(for: .tmux, waiting: [], busy: false, now: 0, interval: 2)
        schedule.signal(backend: .tmux, pane: "%4", now: 1)
        #expect(schedule.next(for: .tmux, waiting: [], busy: true, now: 1, interval: 2) == nil)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 2, interval: 2) == .panes(["%4"]))
        for now in [4.0, 6.0, 8.0] {
            #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: now, interval: 2) == .panes(["%4"]))
        }
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 10, interval: 2) == nil)
    }
    @Test func waitingCardsAreRefreshedWithoutScanningUnrelatedPanes() {
        var schedule = CaptureSchedule()
        _ = schedule.next(for: .tmux, waiting: [], busy: false, now: 0, interval: 2)
        #expect(schedule.next(for: .tmux, waiting: ["%1", "%2"], busy: false, now: 1, interval: 2) == nil)
        #expect(schedule.next(for: .tmux, waiting: ["%1", "%2"], busy: false, now: 2, interval: 2) == .panes(["%1", "%2"]))
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 4, interval: 2) == nil)
    }
    @Test func unknownSourceUsesBoundedFullScans() {
        var schedule = CaptureSchedule()
        _ = schedule.next(for: .terminalApp, waiting: [], busy: false, now: 0, interval: 2)
        schedule.signal(backend: .terminalApp, pane: nil, now: 1)
        for now in [1.0, 3.0, 5.0, 7.0] {
            #expect(schedule.next(for: .terminalApp, waiting: [], busy: false, now: now, interval: 2) == .all)
        }
        #expect(schedule.next(for: .terminalApp, waiting: [], busy: false, now: 9, interval: 2) == nil)
    }
    @Test func newerSignalGetsOwnRetries() {
        var schedule = CaptureSchedule()
        _ = schedule.next(for: .tmux, waiting: [], busy: false, now: 0, interval: 2)
        schedule.signal(backend: .tmux, pane: "%1", now: 1)
        _ = schedule.next(for: .tmux, waiting: [], busy: false, now: 1, interval: 2)
        schedule.signal(backend: .tmux, pane: "%2", now: 1.5)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 1.5, interval: 2) == .panes(["%2"]))
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 3, interval: 2) == .panes(["%1"]))
    }
    @Test func partialObservationPreservesOthersAndRemovesAnsweredPane() {
        let prompt = PromptParse.Prompt(title: "", question: "Continue?", body: "", options: [], canCancel: true)
        let items = ["%1", "%2", "%3"].map { AskRequest(backend: .tmux, pane: .init(id: $0, session: "", command: "", path: ""), prompt: prompt) }
        let merged = ScanSafety.merged(previous: items, observed: [], failedPaneIDs: ["%2"], backend: .tmux, observedPaneIDs: ["%1", "%2"])
        #expect(Set(merged.map(\.pane.id)) == ["%2", "%3"])
    }
}

extension CaptureScheduleTests {
    @Test func waitingHonorsConfiguredIntervalWhileRetriesAreBounded() {
        var schedule = CaptureSchedule()
        _ = schedule.next(for: .tmux, waiting: [], busy: false, now: 0, interval: 10)
        #expect(schedule.next(for: .tmux, waiting: ["%1"], busy: false, now: 3, interval: 10) == nil)
        #expect(schedule.next(for: .tmux, waiting: ["%1"], busy: false, now: 10, interval: 10) == .panes(["%1"]))
        schedule.signal(backend: .tmux, pane: "%2", now: 11)
        #expect(schedule.next(for: .tmux, waiting: ["%1"], busy: false, now: 11, interval: 10) == .panes(["%2"]))
        #expect(schedule.next(for: .tmux, waiting: ["%1"], busy: false, now: 14, interval: 10) == .panes(["%2"]))
    }
    @Test func futureAndOldSignalsAreIgnoredAndUnknownSourceIsLimited() {
        func record(pane: String, at: Double) -> SpoolRecord {
            .init(pane: pane, session: "", at: .init(timeIntervalSince1970: at), message: "", kind: "permission_prompt", cwd: "", screen: "")
        }
        var schedule = CaptureSchedule()
        for backend in [TerminalBackendKind.tmux, .terminalApp] {
            _ = schedule.next(for: backend, waiting: [], busy: false, now: 0, interval: 2)
        }
        schedule.signal(record(pane: "%1", at: 7), backends: [.tmux, .terminalApp], now: 1)
        schedule.signal(record(pane: "%1", at: -Spool.maxAge), backends: [.tmux, .terminalApp], now: 1)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 1, interval: 2) == nil)
        schedule.signal(record(pane: "%1", at: 1), backends: [.tmux, .terminalApp], now: 1)
        #expect(schedule.next(for: .tmux, waiting: [], busy: false, now: 1, interval: 2) == .panes(["%1"]))
        #expect(schedule.next(for: .terminalApp, waiting: [], busy: false, now: 1, interval: 2) == nil)
        schedule.signal(record(pane: "", at: 2), backends: [.tmux, .terminalApp], now: 2)
        #expect(schedule.next(for: .terminalApp, waiting: [], busy: false, now: 2, interval: 2) == .all)
    }
}

extension CaptureScheduleTests {
    @Test func signalsOnAnotherPaneDoNotPostponeWaitingCardRefresh() {
        var schedule = CaptureSchedule()
        _ = schedule.next(for: .tmux, waiting: [], busy: false, now: 0, interval: 2)
        schedule.signal(backend: .tmux, pane: "%2", now: 1)
        #expect(schedule.next(for: .tmux, waiting: ["%1"], busy: false, now: 1, interval: 2) == .panes(["%2"]))
        #expect(schedule.next(for: .tmux, waiting: ["%1"], busy: false, now: 2, interval: 2) == .panes(["%1"]))
    }
}

extension CaptureScheduleTests {
    @Test func deadlinesAndNotificationKinds() {
        var schedule = CaptureSchedule()
        #expect(schedule.deadline(for: .tmux, waiting: [], busy: false, now: 0, interval: 2) == 0)
        _ = schedule.next(for: .tmux, waiting: [], busy: false, now: 0, interval: 2)
        #expect(schedule.deadline(for: .tmux, waiting: [], busy: false, now: 1, interval: 2) == 15)
        #expect(schedule.deadline(for: .tmux, waiting: ["%1"], busy: false, now: 1, interval: 2) == 2)
        #expect(schedule.deadline(for: .tmux, waiting: [], busy: true, now: 1, interval: 2) == nil)
        for kind in ["idle_prompt", "auth_success", "unknown"] {
            let record = SpoolRecord(pane: "%1", session: "", at: .init(timeIntervalSince1970: 1), message: "", kind: kind, cwd: "", screen: "")
            schedule.signal(record, backends: [.tmux], now: 1)
        }
        #expect(schedule.deadline(for: .tmux, waiting: [], busy: false, now: 1, interval: 2) == 15)
        for kind in ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input", "worker_permission_prompt", nil] {
            let record = SpoolRecord(pane: "%1", session: "", at: .init(timeIntervalSince1970: 1), message: "", kind: kind, cwd: "", screen: "")
            schedule.signal(record, backends: [.tmux], now: 1)
            #expect(schedule.deadline(for: .tmux, waiting: [], busy: false, now: 1, interval: 2) == 1)
        }
    }
}
