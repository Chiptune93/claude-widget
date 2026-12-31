import SwiftUI

/// **터미널의 연장이지 알림이 아니다.**
///
/// 색이 사는 세계는 페인 안이다 — 단일 hue 의 어두운 표면, 그 위에 거의 안 보이는
/// 경계선, 그리고 «기다리는 중» 하나에만 쓰는 앰버. 깊이는 **경계선만** 쓴다.
/// 어두운 표면에서 그림자는 읽히지 않고, 억지로 넣으면 떠 있는 카드가 아니라
/// 더러운 가장자리가 된다.
enum Design {

    // 표면 — hue 는 하나, 밝기만 올린다.
    static let base = Color(red: 0.102, green: 0.102, blue: 0.110)
    static let raised = Color(red: 0.129, green: 0.129, blue: 0.141)
    static let inset = Color(red: 0.078, green: 0.078, blue: 0.086)

    // 경계 — 찾으면 보이고, 안 찾으면 안 보인다.
    static let border = Color.white.opacity(0.08)
    static let borderStrong = Color.white.opacity(0.14)

    // 글자 네 단계. 두 단계만 쓰면 위계가 납작해진다.
    static let primary = Color.white.opacity(0.92)
    static let secondary = Color.white.opacity(0.62)
    static let tertiary = Color.white.opacity(0.42)
    static let muted = Color.white.opacity(0.28)

    /// 액센트는 하나뿐이다 — **기다리는 중**. 장식으로 쓰지 않는다.
    static let waiting = Color(red: 0.910, green: 0.639, blue: 0.239)

    // 간격 — 4 의 배수, 작업대 밀도.
    static let gapMicro: CGFloat = 4
    static let gapTight: CGFloat = 8
    static let gap: CGFloat = 12
    static let gapSection: CGFloat = 16

    static let radiusCard: CGFloat = 12
    static let radiusRow: CGFloat = 6

    // 타입 — 크롬은 SF Pro, 명령은 SF Mono. 명령이 히어로다.
    static let command = Font.system(size: 15, weight: .medium, design: .monospaced)
    static let body = Font.system(size: 12, weight: .regular)
    /// 섹션 제목. 항목 라벨(`label`)보다 한 단 위여야 제목으로 읽힌다 —
    /// 둘이 같은 크기면 목록이 통째로 평평해진다.
    static let heading = Font.system(size: 13, weight: .semibold)
    static let label = Font.system(size: 12, weight: .medium)
    static let meta = Font.system(size: 11, weight: .medium)
    static let badge = Font.system(size: 11, weight: .semibold, design: .monospaced)
}
