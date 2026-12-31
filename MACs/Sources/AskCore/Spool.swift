import Foundation

/// 훅이 남긴 기록 한 건.
///
/// `hook/askbox-hook.sh` 가 Claude Code 의 `Notification` 훅에서 떨군다.
/// 앱이 켜져 있으면 우선 캡처할 위치를 알리고, 꺼져 있던 구간은 기록으로 남긴다.
public struct SpoolRecord: Equatable, Sendable {
    public let pane: String
    public let session: String
    public let at: Date
    public let message: String
    /// `permission_prompt` 처럼 훅이 알려주는 종류. 없을 수도 있다.
    public let kind: String?
    public let cwd: String
    public let screen: String

    public init(
        pane: String, session: String, at: Date, message: String,
        kind: String?, cwd: String, screen: String
    ) {
        self.pane = pane
        self.session = session
        self.at = at
        self.message = message
        self.kind = kind
        self.cwd = cwd
        self.screen = screen
    }

    /// **승인을 기다리느라 막힌 것인가**, 아니면 그냥 입력을 기다리는 중인가.
    ///
    /// 훅은 둘 다 보낸다(`permission_prompt` · 유휴 알림). 같게 세면 「멈춰 있었다」 가
    /// 부풀어 정작 결재가 필요했던 건이 묻힌다 — 유휴는 기록만 남기고 세지 않는다.
    public var isPermissionPrompt: Bool { kind == "permission_prompt" }

    /// 사람이 읽을 이름 — 작업 폴더의 마지막 조각.
    public var displayName: String {
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? session : name
    }
}

public enum Spool {

    /// 이보다 오래된 기록은 버린다. **어제 일을 오늘 알려도 할 수 있는 것이 없고**,
    /// 쌓인 옛 기록이 오늘의 신호를 묻는다.
    public static let maxAge: TimeInterval = 12 * 60 * 60

    /// 훅이 쓴 JSON 한 장을 읽는다. 어긋나면 `nil` — 손으로 건드린 파일이 섞일 수 있다.
    public static func record(from data: Data) -> SpoolRecord? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pane = object["pane"] as? String,
              let timestamp = object["ts"] as? Double, timestamp.isFinite,
              let hook = object["hook"] as? [String: Any]
        else { return nil }

        return SpoolRecord(
            pane: pane,
            session: object["tmuxSession"] as? String ?? "",
            at: Date(timeIntervalSince1970: timestamp),
            message: hook["message"] as? String ?? "",
            kind: hook["notification_type"] as? String,
            cwd: hook["cwd"] as? String ?? "",
            screen: object["screen"] as? String ?? "")
    }

    /// **놓친 것** — 훅은 기록했는데 지금 그 페인이 묻고 있지 않은 것.
    ///
    /// 지금 묻고 있는 것은 빼야 한다. 그건 카드가 이미 보여 주고 있어서,
    /// 「놓쳤다」 고 또 말하면 같은 일을 두 번 알리는 셈이다.
    public static func missed(
        _ records: [SpoolRecord], livePanes: Set<String>, now: Date = Date()
    ) -> [SpoolRecord] {
        records
            .filter { now.timeIntervalSince($0.at) < maxAge }
            .filter { !livePanes.contains($0.pane) }
            .sorted { $0.at > $1.at }
    }

    /// 화면에 띄울 한 줄. 세는 것은 **승인 대기뿐**이다.
    public static func summary(count: Int) -> String? {
        guard count > 0 else { return nil }
        return "자리를 비운 사이 승인 \(count)건이 멈춰 있었습니다"
    }

    /// 안내로 띄울 것 — 승인 대기만.
    public static func blocking(_ records: [SpoolRecord]) -> [SpoolRecord] {
        records.filter(\.isPermissionPrompt)
    }
}
