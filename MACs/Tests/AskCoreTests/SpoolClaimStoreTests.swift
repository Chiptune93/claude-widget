import Foundation
import Testing
@testable import AskCore

@Suite("훅 파일 점유와 복구")
struct SpoolClaimStoreTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("askbox-spool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func record() -> Data {
        Data("""
        {"ts":1758000000,"pane":"%1","hook":{"message":"permission_prompt"}}
        """.utf8)
    }

    @Test("점유 뒤 새로 도착한 파일은 지우지 않는다")
    func preciseFinish() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("first.json")
        let second = dir.appendingPathComponent("second.json")
        try record().write(to: first)

        let claimed = SpoolClaimStore.claim(in: dir)
        #expect(claimed.count == 1)
        try record().write(to: second)
        SpoolClaimStore.finish(claimed)
        #expect(FileManager.default.fileExists(atPath: second.path))
        #expect(SpoolClaimStore.claim(in: dir).count == 1)
    }

    @Test("다른 실행기의 살아 있는 점유 파일은 재소비하지 않고 오래된 것은 복구한다")
    func recoversCrash() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try record().write(to: dir.appendingPathComponent("first.json"))
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        let first = SpoolClaimStore.claim(in: dir, now: start)
        #expect(first.count == 1)
        #expect(SpoolClaimStore.claim(in: dir, now: start.addingTimeInterval(20)).isEmpty)
        let recovered = SpoolClaimStore.claim(in: dir, now: start.addingTimeInterval(121))
        #expect(recovered.count == 1)
        #expect(recovered[0].record.pane == "%1")
        SpoolClaimStore.finish(recovered)
        #expect(SpoolClaimStore.claim(in: dir, now: start.addingTimeInterval(122)).isEmpty)
    }

    @Test("깨진 JSON은 격리하고 매 스캔마다 이름을 늘리지 않는다")
    func quarantinesMalformed() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("broken".utf8).write(to: dir.appendingPathComponent("bad.json"))
        #expect(SpoolClaimStore.claim(in: dir).isEmpty)
        #expect(FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("bad.json.invalid").path))
        #expect(SpoolClaimStore.claim(in: dir, now: Date().addingTimeInterval(300)).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 1)
    }
}

extension SpoolClaimStoreTests {
    @Test("초기 기록 저장을 기다리는 자기 점유 파일은 다시 소비하지 않는다")
    func excludesOwnedClaims() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try record().write(to: dir.appendingPathComponent("first.json"))
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let first = SpoolClaimStore.claim(in: dir, now: now)
        #expect(first.count == 1)
        #expect(SpoolClaimStore.claim(in: dir, now: now.addingTimeInterval(121), excluding: Set(first.map(\.url))).isEmpty)
        #expect(FileManager.default.fileExists(atPath: first[0].url.path))
        SpoolClaimStore.finish(first)
    }
}
