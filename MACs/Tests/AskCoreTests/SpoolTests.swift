import Testing
import Foundation
@testable import AskCore

private func spoolJSON(
    pane: String, ts: Double, cwd: String = "/Users/you/repo", message: String = "Claude needs your permission"
) -> Data {
    Data("""
        {
          "schema": 1,
          "ts": \(ts),
          "pane": "\(pane)",
          "tmuxSession": "scratch-x",
          "hook": {
            "session_id": "abc",
            "cwd": "\(cwd)",
            "message": "\(message)",
            "notification_type": "permission_prompt"
          },
          "screen": "화면 내용"
        }
        """.utf8)
}

@Suite("훅이 남긴 기록 읽기")
struct SpoolRecordTests {

    @Test("훅이 실제로 쓰는 모양을 읽는다")
    func parsesHookShape() throws {
        let record = try #require(Spool.record(from: spoolJSON(pane: "%48", ts: 1_758_000_000)))
        #expect(record.pane == "%48")
        #expect(record.at == Date(timeIntervalSince1970: 1_758_000_000))
        #expect(record.message == "Claude needs your permission")
        #expect(record.kind == "permission_prompt")
        #expect(record.displayName == "repo")
    }

    @Test("어긋난 파일은 버린다 — 손으로 건드린 것이 섞일 수 있다")
    func rejectsGarbage() {
        #expect(Spool.record(from: Data("not json".utf8)) == nil)
        #expect(Spool.record(from: Data("{}".utf8)) == nil)
    }
}

@Suite("자리를 비운 사이 놓친 것")
struct MissedRequestTests {

    private let now = Date(timeIntervalSince1970: 1_758_100_000)

    private func record(_ pane: String, minutesAgo: Double) -> SpoolRecord {
        Spool.record(from: spoolJSON(pane: pane, ts: now.timeIntervalSince1970 - minutesAgo * 60))!
    }

    @Test("지금 묻고 있는 것은 놓친 것이 아니다 — 카드가 이미 보여 준다")
    func excludesLive() {
        let missed = Spool.missed(
            [record("%1", minutesAgo: 5), record("%2", minutesAgo: 5)],
            livePanes: ["%1"], now: now)
        #expect(missed.map(\.pane) == ["%2"])
    }

    @Test("오래된 것은 버린다 — 어제 일을 오늘 알려도 할 수 있는 게 없다")
    func dropsStale() {
        let missed = Spool.missed(
            [record("%1", minutesAgo: 60 * 30)], livePanes: [], now: now)
        #expect(missed.isEmpty)
    }

    @Test("최근 것이 앞이다")
    func newestFirst() {
        let missed = Spool.missed(
            [record("%1", minutesAgo: 60), record("%2", minutesAgo: 5)],
            livePanes: [], now: now)
        #expect(missed.map(\.pane) == ["%2", "%1"])
    }

    @Test("몇 건인지 한 줄로 말한다")
    func summary() {
        #expect(Spool.summary(count: 0) == nil)
        #expect(Spool.summary(count: 1)?.contains("1건") == true)
        #expect(Spool.summary(count: 3)?.contains("3건") == true)
    }
}

@Suite("활동 기록")
struct ActivityLogTests {
    @Test("새 응답 기록은 자유 입력과 선택지 원문을 남기지 않는다")
    func responsePrivacy() {
        #expect(ActivityEntry.recordedChoice(option: 4, typedText: "private answer") == nil)
        #expect(ActivityEntry.recordedChoice(option: 4, typedText: nil) == "선택지 4")
    }


    @Test("한 줄씩 쓰고 한 줄씩 읽는다 — 중간이 깨져도 나머지는 산다")
    func roundTripsLines() throws {
        let entries = [
            ActivityEntry(
                at: Date(timeIntervalSince1970: 100), kind: .answered, pane: "%1",
                place: "repo", question: "Do you want to proceed?", choice: "Yes"),
            ActivityEntry(
                at: Date(timeIntervalSince1970: 200), kind: .cancelled, pane: "%2",
                place: "other", question: "Do you want to create x?", choice: nil),
        ]
        let text = entries.map(ActivityEntry.line(for:)).joined(separator: "\n")
        let parsed = ActivityEntry.entries(fromLines: text + "\n깨진 줄\n")
        #expect(parsed.count == 2)
        #expect(parsed[0].choice == "Yes")
        #expect(parsed[1].kind == .cancelled)
    }

    @Test("최근 것이 앞으로 오고 상한을 지킨다")
    func newestFirstBounded() {
        let many = (0..<50).map {
            ActivityEntry(
                at: Date(timeIntervalSince1970: Double($0)), kind: .asked, pane: "%1",
                place: "repo", question: "q\($0)", choice: nil)
        }
        let recent = ActivityEntry.recent(many, limit: 5)
        #expect(recent.count == 5)
        #expect(recent.first?.question == "q49")
    }

    @Test("무엇을 했는지 사람 말로 적는다")
    func describesKind() {
        #expect(ActivityEntry.Kind.answered.title == "응답 전송")
        #expect(ActivityEntry.Kind.cancelled.title == "취소 전송")
        #expect(ActivityEntry.Kind.missed.title == "놓침")
        #expect(ActivityEntry.Kind.asked.title == "물음")
    }
}

@Suite("승인 대기와 그냥 대기를 가른다")
struct SpoolKindTests {

    private func record(type: String?) -> SpoolRecord {
        SpoolRecord(
            pane: "%1", session: "s", at: Date(), message: "m",
            kind: type, cwd: "/r", screen: "")
    }

    @Test("승인 대기만 «멈춰 있었다» 로 센다")
    func countsOnlyPermission() {
        let records = [record(type: "permission_prompt"), record(type: "idle"), record(type: nil)]
        #expect(Spool.blocking(records).count == 1)
    }

    @Test("안내 문구가 승인 건수임을 밝힌다")
    func summaryMentionsApproval() {
        #expect(Spool.summary(count: 2)?.contains("승인 2건") == true)
    }
}

extension SpoolRecordTests {
    @Test("tmux 밖의 Notification도 제한적 재스캔 신호로 읽는다")
    func acceptsUnmappedNotification() throws {
        let record = try #require(Spool.record(from: spoolJSON(pane: "", ts: 1_758_000_000)))
        #expect(record.pane.isEmpty)
        #expect(record.kind == "permission_prompt")
    }
}
