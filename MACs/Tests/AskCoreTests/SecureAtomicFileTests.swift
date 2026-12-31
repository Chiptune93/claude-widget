import Foundation
import Testing
@testable import AskCore

@Suite("설정 파일 원자 저장")
struct SecureAtomicFileTests {
    @Test("기존 파일을 교체하고 소유자만 읽게 한다")
    func replacesPrivately() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("askbox-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("settings.json")
        try SecureAtomicFile.write(Data("old".utf8), to: file)
        try SecureAtomicFile.write(Data("new".utf8), to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "new")
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test("저장 실패는 조용히 성공 처리하지 않는다")
    func reportsFailure() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("askbox-file-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("occupied".utf8).write(to: directory)
        #expect(throws: (any Error).self) {
            try SecureAtomicFile.write(Data("x".utf8),
                                       to: directory.appendingPathComponent("settings.json"))
        }
    }
}
