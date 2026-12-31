import Foundation
import Darwin

/// 외부 터미널 명령의 시간과 출력량을 제한한다.
public enum ProcessRunner {
    public static let timeout: TimeInterval = 6
    public static let maxOutputBytes = 4 * 1024 * 1024

    public static func execute(
        _ path: String, _ arguments: [String],
        timeout: TimeInterval = timeout, maxOutputBytes: Int = maxOutputBytes
    ) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }

        let output = DispatchGroup()
        let state = OutputState()
        output.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { output.leave() }
            while true {
                guard let chunk = try? pipe.fileHandleForReading.read(upToCount: 64 * 1024),
                      !chunk.isEmpty else { return }
                if !state.add(chunk, limit: maxOutputBytes) {
                    if process.isRunning { process.terminate() }
                    return
                }
            }
        }
        let deadline = DispatchTime.now() + timeout
        if output.wait(timeout: deadline) == .timedOut {
            stop(process, finished: finished)
            try? pipe.fileHandleForReading.close()
            return nil
        }
        if finished.wait(timeout: deadline) == .timedOut {
            stop(process, finished: finished)
            try? pipe.fileHandleForReading.close()
            return nil
        }
        guard process.terminationStatus == 0, !state.overflow else { return nil }
        return String(data: state.data, encoding: .utf8)
    }

    private static func stop(_ process: Process, finished: DispatchSemaphore) {
        if process.isRunning { process.terminate() }
        if finished.wait(timeout: .now() + 0.25) == .timedOut, process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }
}

private final class OutputState: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    private var exceeded = false
    var overflow: Bool { lock.withLock { exceeded } }
    var data: Data { lock.withLock { storage } }
    func add(_ chunk: Data, limit: Int) -> Bool {
        lock.withLock {
            guard storage.count + chunk.count <= limit else {
                exceeded = true
                return false
            }
            storage.append(chunk)
            return true
        }
    }
}
