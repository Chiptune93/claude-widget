import Foundation

/// 무엇을 언제 했는가.
///
/// **승인은 되돌리기 어려운 행위인데 되짚을 기록이 없었다.** 「아까 뭘 승인했지」 를
/// 확인할 방법이 없으면, 위젯은 편하지만 무책임한 도구가 된다.
public struct ActivityEntry: Codable, Equatable, Sendable {

    public enum Kind: String, Codable, Sendable {
        /// 물음이 떴다.
        case asked
        /// 위젯에서 답했다.
        case answered
        /// 위젯에서 취소했다.
        case cancelled
        /// 화면은 같았지만 키 전달에 실패했다.
        case failed
        /// 전송 직전 화면이 바뀌어 키를 보내지 않았다.
        case changed
        /// 앱이 꺼져 있는 동안 지나갔다 — 승인 대기.
        case missed
        /// 앱이 꺼져 있는 동안 지나갔다 — 그냥 입력 대기(막힌 것은 아니다).
        case idle

        public var title: String {
            switch self {
            case .asked: return "물음"
            case .answered: return "응답 전송"
            case .cancelled: return "취소 전송"
            case .failed: return "전송 실패"
            case .changed: return "대상 변경"
            case .missed: return "놓침"
            case .idle: return "대기"
            }
        }
    }

    public let at: Date
    public let kind: Kind
    public let pane: String
    public let place: String
    public let question: String
    /// 무엇을 골랐는가. 취소·놓침이면 없다.
    public let choice: String?

    public init(
        at: Date, kind: Kind, pane: String, place: String, question: String, choice: String?
    ) {
        self.at = at
        self.kind = kind
        self.pane = pane
        self.place = place
        self.question = question
        self.choice = choice
    }

    /// 입력된 답변이 선택지 라벨로 나타나도 원문을 이력에 옮기지 않는다.
    public static func recordedChoice(option: Int, typedText: String?) -> String? {
        typedText == nil ? "선택지 \(option)" : nil
    }

    /// 여러 개를 고른 답. **번호만 남긴다** — 라벨 원문은 옮기지 않는다(기록 정책).
    public static func recordedChoice(checked: Set<Int>) -> String {
        checked.isEmpty ? "선택 없음" : "선택지 " + checked.sorted().map(String.init).joined(separator: ", ")
    }

    // MARK: - 줄 단위 저장

    /// **한 줄에 한 건.** 덧붙이기만 하면 되고, 중간이 깨져도 나머지는 살아남는다 —
    /// 통째로 한 JSON 배열이면 한 줄이 깨질 때 전부를 잃는다.
    public static func line(for entry: ActivityEntry) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(entry),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    public static func entries(fromLines text: String) -> [ActivityEntry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return text.components(separatedBy: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
            return try? decoder.decode(ActivityEntry.self, from: data)
        }
    }

    /// 최근 것이 앞. 화면에 보여 줄 만큼만.
    public static func recent(_ entries: [ActivityEntry], limit: Int) -> [ActivityEntry] {
        entries.sorted { $0.at > $1.at }.prefix(max(0, limit)).map { $0 }
    }
}
