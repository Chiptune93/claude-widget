import Foundation
import Observation
import AskCore

/// 설정 파일 한 장. **정본은 디스크다** — 앱을 다시 빌드하지 않고 손으로 고칠 수 있다.
@MainActor
@Observable
final class SettingsStore {

    private(set) var settings: AskSettings = .default
    private(set) var saveError: String?

    /// 경로 계산일 뿐이라 어느 스레드에서 불러도 된다 — 파일 저장소들이 공유한다.
    nonisolated static var fileURL: URL {
        root.appendingPathComponent("settings.json")
    }

    /// 설정 · 기록 · 훅 spool 이 사는 폴더.
    nonisolated static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent(appFolder, isDirectory: true)
    }

    /// **이름이 바뀌면 쓰던 것도 따라와야 한다.**
    ///
    /// 폴더에는 설정만 있는 게 아니라 **무엇을 언제 골랐는지의 기록**(`history.jsonl`)이
    /// 들어 있다. 이름을 바꾸면서 그냥 새 폴더를 만들면 그 기록이 조용히 사라진 것처럼
    /// 보인다 — 파일은 남아 있는데 아무도 안 읽으니 되짚을 수가 없다.
    ///
    /// 그래서 **새 폴더에 없는 것만** 옛 폴더에서 옮겨 온다. 이미 있는 것은 건드리지
    /// 않는다 — 쓰고 있는 것을 옛 것으로 덮는 쪽이 훨씬 나쁘다.
    ///
    /// 폴더째 옮기지 않는 이유는 **훅이 앱보다 먼저 뛸 수 있기** 때문이다. 훅은 앱이
    /// 한 번도 안 떴어도 `pending/` 을 만든다. 그때 「새 폴더가 있으니 이관 끝」 으로
    /// 판정하면 기록이 옛 폴더에 남은 채 영영 안 읽힌다.
    nonisolated private static let appFolder = "Askbox"
    nonisolated private static let previousFolders = ["ClaudeAsk", "ScratchAsk"]
    nonisolated private static let carried = ["settings.json", "history.jsonl", "pending", "window.log", "login.log"]

    nonisolated static func migrateIfNeeded() {
        let manager = FileManager.default
        let base = root.deletingLastPathComponent()
        for name in previousFolders {
            let old = base.appendingPathComponent(name, isDirectory: true)
            guard manager.fileExists(atPath: old.path) else { continue }
            try? manager.createDirectory(at: root, withIntermediateDirectories: true)
            for item in carried {
                let source = old.appendingPathComponent(item)
                let target = root.appendingPathComponent(item)
                guard manager.fileExists(atPath: source.path),
                      !manager.fileExists(atPath: target.path)
                else { continue }
                try? manager.moveItem(at: source, to: target)
            }
            // 다 옮겨 비었으면 치운다. **비었을 때만** — 안 옮긴 것이 남아 있으면 둔다.
            if let rest = try? manager.contentsOfDirectory(atPath: old.path), rest.isEmpty {
                try? manager.removeItem(at: old)
            }
        }
    }

    init() {
        Self.migrateIfNeeded()
        load()
    }

    /// **읽기 실패는 기본값으로 넘어간다.** 파일이 깨졌다고 앱이 안 뜨면,
    /// 사용자는 고칠 화면조차 못 연다.
    func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let decoded = try? JSONDecoder().decode(AskSettings.self, from: data)
        else {
            settings = .default
            return
        }
        settings = decoded
    }

    func update(_ transform: (AskSettings) -> AskSettings) {
        let previous = settings
        settings = transform(settings)
        if !save() { settings = previous }
    }

    @discardableResult
    private func save() -> Bool {
        let url = Self.fileURL
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try SecureAtomicFile.write(data, to: url)
            saveError = nil
            return true
        } catch {
            saveError = "설정을 저장하지 못했습니다. 저장 위치의 권한을 확인하세요."
            return false
        }
    }
}
