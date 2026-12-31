import Foundation
import Darwin

/// 파일 이벤트는 힌트다. 감시가 끊기거나 이벤트가 합쳐져도 복구 주기에 다시 확인한다.
@MainActor
public final class SpoolWatcher {
    public enum State: String, Sendable { case stopped, watching, recovering }
    public private(set) var state: State = .stopped
    private let directory: URL
    private let recoveryInterval: TimeInterval
    private let debounce: Duration
    private let onChange: @MainActor () -> Void
    private let onState: @MainActor (State) -> Void
    private var source: (any DispatchSourceFileSystemObject)?
    private var descriptor: Int32 = -1
    private var recovery: Timer?
    private var pending: Task<Void, Never>?
    private var running = false
    private var generation = 0
    private var attachment = 0

    public init(directory: URL, recoveryInterval: TimeInterval = 15,
                debounce: Duration = .milliseconds(120),
                onChange: @escaping @MainActor () -> Void,
                onState: @escaping @MainActor (State) -> Void = { _ in }) {
        self.directory = directory
        self.recoveryInterval = max(0.05, recoveryInterval)
        self.debounce = debounce
        self.onChange = onChange
        self.onState = onState
    }

    public func start() {
        guard !running else { return }
        running = true
        generation += 1
        repair()
        notifySoon()
        let epoch = generation
        let timer = Timer(timeInterval: recoveryInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running, self.generation == epoch else { return }
                self.repair()
                self.notifySoon()
            }
        }
        recovery = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    public func stop() {
        running = false
        generation += 1
        recovery?.invalidate()
        recovery = nil
        pending?.cancel()
        pending = nil
        detach()
        setState(.stopped)
    }

    private func setState(_ next: State) {
        guard state != next else { return }
        state = next
        onState(next)
    }

    private func repair() {
        guard running else { return }
        if descriptor >= 0 {
            var opened = stat(); var current = stat()
            if fstat(descriptor, &opened) == 0, lstat(directory.path, &current) == 0,
               current.st_mode & S_IFMT == S_IFDIR,
               opened.st_ino == current.st_ino, opened.st_dev == current.st_dev { return }
            detach()
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { setState(.recovering); return }
        let fd = open(directory.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { setState(.recovering); return }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            close(fd); setState(.recovering); return
        }
        descriptor = fd
        attachment += 1
        let token = attachment
        let epoch = generation
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename, .delete, .revoke], queue: .main)
        watcher.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.running, self.generation == epoch, self.attachment == token else { return }
                // Task로 넘기는 사이 DispatchSource.data가 소진될 수 있어 경로와 FD를 직접 대조한다.
                self.repair()
                self.notifySoon()
            }
        }
        watcher.setCancelHandler { close(fd) }
        source = watcher
        watcher.resume()
        setState(.watching)
    }

    private func detach() {
        attachment += 1
        source?.cancel()
        source = nil
        descriptor = -1
    }

    private func notifySoon() {
        // 이미 예약한 배치를 밀지 않는다. 계속 쓰는 생산자가 있어도 소비가 굶지 않는다.
        guard pending == nil, running else { return }
        let epoch = generation
        pending = Task { [weak self, debounce] in
            do { try await Task.sleep(for: debounce) } catch { return }
            guard let self, self.running, self.generation == epoch else { return }
            self.pending = nil
            self.onChange()
        }
    }
}
