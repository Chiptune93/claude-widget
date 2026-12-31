import Foundation

/// 위젯이 지금 어떤 상태인가. **GIF 는 이 셋에 각각 걸린다.**
public enum WidgetState: String, Codable, CaseIterable, Sendable {
    /// 묻는 것이 없다. 위젯은 살아 있지만 조용하다.
    case idle
    /// 하나가 묻고 있다.
    case asking
    /// 둘 이상이 밀려 있다 — 답해도 다음이 기다린다.
    case queued

    public var title: String {
        switch self {
        case .idle: return "대기 중"
        case .asking: return "묻는 중"
        case .queued: return "밀려 있음"
        }
    }

    /// 앱이 함께 싣고 다니는 기본 그림의 파일 이름.
    ///
    /// **기본값이 있어야 처음 켠 사람이 빈 상자를 보지 않는다.** 그리고 사용자가
    /// 고른 파일이 사라져도(다운로드 폴더를 비우는 일은 흔하다) 위젯이 얼굴을 잃지 않는다.
    public var defaultMascotName: String { "\(rawValue).gif" }

    /// 관측 결과에서 상태를 정한다.
    public static func of(waiting count: Int) -> WidgetState {
        switch count {
        case 0: return .idle
        case 1: return .asking
        default: return .queued
        }
    }
}

/// 사용자가 고른 것들. **파일이 정본이다** — 앱을 다시 빌드하지 않고 바꾼다.
public struct AskSettings: Codable, Equatable, Sendable {

    /// **어느 터미널들에서** 읽고 쓸 것인가.
    ///
    /// 하나만 고르게 했던 때가 있었는데, 그러면 tmux 를 고른 순간 tmux 밖에서 도는
    /// 세션이 통째로 안 보인다. 이 앱이 하려는 일은 «이 기계에서 도는 모든 터미널의
    /// 승인 요청을 모으는 것» 이라, 고른 것들을 **동시에** 훑는다.
    public var backends: Set<TerminalBackendKind>

    /// 화면·키를 보낼 대표 하나. 목록 순서를 고정해 매번 같은 것이 나오게 한다.
    public var primaryBackend: TerminalBackendKind {
        TerminalBackendKind.allCases.first { backends.contains($0) } ?? .tmux
    }

    /// 화면을 얼마나 자주 읽는가. 너무 짧으면 초당 프로세스를 수십 개 띄우고,
    /// 너무 길면 «즉시» 가 거짓이 된다.
    public var pollInterval: Double

    /// 상태별 GIF 절대경로. 비어 있으면 그 상태에서는 그림 없이 돈다 —
    /// **GIF 가 없다고 위젯이 멈추지는 않는다.**
    public var gifs: [String: String]

    public static let `default` = AskSettings(
        backends: [.tmux], pollInterval: 2.0, gifs: [:])

    public init(
        backends: Set<TerminalBackendKind>, pollInterval: Double, gifs: [String: String]
    ) {
        // **빈 목록은 허용하지 않는다** — 다 끄면 위젯이 아무것도 보지 못하는데,
        // 화면에는 「묻는 게 없다」 와 똑같이 보인다.
        self.backends = backends.isEmpty ? [.tmux] : backends
        self.pollInterval = pollInterval
        self.gifs = gifs
    }

    /// **빠진 열쇠는 기본값으로 채운다.** 설정 파일은 사람이 손으로 고치고, 앱은
    /// 판올림되면서 열쇠가 는다. 하나 없다고 전체를 못 읽겠다고 하면, 사용자는
    /// 자기 설정이 통째로 날아가는 것을 본다.
    private enum CodingKeys: String, CodingKey {
        case backends, backend, pollInterval, gifs
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // 순서를 고정해 저장한다 — 파일이 매번 달라지면 사람이 읽기 어렵다.
        try container.encode(
            TerminalBackendKind.allCases.filter(backends.contains).map(\.rawValue),
            forKey: .backends)
        try container.encode(pollInterval, forKey: .pollInterval)
        try container.encode(gifs, forKey: .gifs)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 새 열쇠를 먼저 보고, 없으면 **옛 설정 하나짜리**를 이어받는다 —
        // 판올림으로 쓰던 사람의 선택이 사라지면 안 된다.
        let listed = (try? container.decode([String].self, forKey: .backends))?
            .compactMap(TerminalBackendKind.init(rawValue:))
        let legacy = (try? container.decode(TerminalBackendKind.self, forKey: .backend)).map { [$0] }
        let resolved = Set(listed ?? legacy ?? [])
        backends = resolved.isEmpty ? AskSettings.default.backends : resolved
        let interval =
            (try? container.decode(Double.self, forKey: .pollInterval))
            ?? AskSettings.default.pollInterval
        pollInterval = AskSettings.clamp(interval)
        gifs = (try? container.decode([String: String].self, forKey: .gifs)) ?? [:]
    }

    /// 손으로 쓴 값이 들어오는 자리라 범위를 잡아 둔다 — `0` 이면 앱이 스스로를 멈춘다.
    public static func clamp(_ interval: Double) -> Double {
        min(max(interval, 0.5), 30)
    }

    public func gif(for state: WidgetState) -> String? {
        guard let path = gifs[state.rawValue], !path.isEmpty else { return nil }
        return path
    }

    public func settingGif(_ path: String?, for state: WidgetState) -> AskSettings {
        var updated = gifs
        if let path, !path.isEmpty {
            updated[state.rawValue] = path
        } else {
            updated[state.rawValue] = nil
        }
        return AskSettings(
            backends: backends, pollInterval: pollInterval, gifs: updated)
    }

    /// 하나를 켜거나 끈다. **마지막 하나는 끌 수 없다.**
    public func settingBackend(_ kind: TerminalBackendKind, enabled: Bool) -> AskSettings {
        var updated = backends
        if enabled {
            updated.insert(kind)
        } else {
            guard updated.count > 1 else { return self }
            updated.remove(kind)
        }
        return AskSettings(
            backends: updated, pollInterval: pollInterval, gifs: gifs)
    }

    public func settingPollInterval(_ interval: Double) -> AskSettings {
        AskSettings(
            backends: backends, pollInterval: AskSettings.clamp(interval), gifs: gifs)
    }

}
