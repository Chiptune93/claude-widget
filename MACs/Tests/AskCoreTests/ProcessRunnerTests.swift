import Foundation
import Testing
@testable import AskCore

@Suite("외부 명령 제한")
struct ProcessRunnerTests {
    @Test("종료코드가 실패면 출력이 있어도 실패한다")
    func exitStatus() {
        #expect(ProcessRunner.execute("/bin/sh", ["-c", "printf bad; exit 2"]) == nil)
    }

    @Test("표준출력을 닫고 멈춰도 시간 제한을 지킨다")
    func timeoutAfterEOF() {
        let start = Date()
        let result = ProcessRunner.execute("/bin/sh", ["-c", "exec 1>&-; sleep 2"],
                                           timeout: 0.1)
        #expect(result == nil)
        #expect(Date().timeIntervalSince(start) < 1)
    }

    @Test("출력 상한을 넘으면 실패한다")
    func outputLimit() {
        let result = ProcessRunner.execute("/bin/sh", ["-c", "while :; do printf x; done"],
                                           timeout: 1, maxOutputBytes: 1024)
        #expect(result == nil)
    }

    @Test("SIGTERM을 무시해도 강제 종료하고 돌아온다")
    func ignoresTerm() {
        let start = Date()
        let result = ProcessRunner.execute("/bin/sh", ["-c",
            "exec 1>&-; trap '' TERM; while :; do :; done"], timeout: 0.1)
        #expect(result == nil)
        #expect(Date().timeIntervalSince(start) < 1)
    }
    @Test("손자 프로세스가 출력 파이프를 잡고 있어도 시간 제한을 지킨다")
    func inheritedOutputPipe() {
        let start = Date()
        let result = ProcessRunner.execute("/bin/sh", ["-c", "sleep 2 & exit 0"], timeout: 0.1)
        #expect(result == nil)
        #expect(Date().timeIntervalSince(start) < 1)
    }

}
