import Foundation
import CoreGraphics

/// 카드가 마스코트의 **어느 쪽으로** 자라는가.
///
/// 마스코트는 사용자가 둔 자리이고 카드는 거기서 자란다. 자라는 방향이 고정이면
/// 위젯을 화면 왼쪽 위로 옮겼을 때 카드가 화면 밖으로 나가 **답을 고를 수 없게 된다.**
/// 그래서 놓인 사분면을 보고 빈 쪽으로 자란다.
///
/// 좌표계는 AppKit — 원점 왼쪽 **아래**, y 가 위로.
public struct Placement: Equatable, Sendable {
    /// 카드가 마스코트의 왼쪽으로 자란다.
    public let growsLeft: Bool
    /// 카드가 마스코트의 위로 자란다.
    public let growsUp: Bool

    public init(growsLeft: Bool, growsUp: Bool) {
        self.growsLeft = growsLeft
        self.growsUp = growsUp
    }

    /// 놓인 자리로 방향을 정한다 — **화면의 가운데를 기준**으로 넓은 쪽.
    public init(mascot: CGRect, screen: CGRect) {
        growsLeft = mascot.midX > screen.midX
        growsUp = mascot.midY < screen.midY
    }

    /// 이 점을 품은 화면. 없으면 nil — **모니터를 뗀 자리를 그대로 복원하면
    /// 창이 아무 화면에도 없게 된다** (그러면 사용자는 앱이 안 뜬다고 본다).
    public static func screen(containing point: CGPoint, in screens: [CGRect]) -> CGRect? {
        screens.first { $0.contains(point) }
    }
}

/// 창 안에서 마스코트가 어디 앉는지 아는 자.
///
/// 창 크기는 SwiftUI 가 정하고 AppKit 은 **왼쪽 아래**를 붙잡고 키운다. 그대로 두면
/// 카드가 생길 때마다 마스코트가 움직인다 — 사용자가 둔 자리가 미끄러진다.
/// 그래서 창 원점을 매번 다시 계산해 마스코트를 제자리에 못 박는다.
public struct PanelMetrics: Equatable, Sendable {
    public let mascot: CGFloat
    public let padding: CGFloat
    public let gap: CGFloat

    public init(mascot: CGFloat, padding: CGFloat, gap: CGFloat) {
        self.mascot = mascot
        self.padding = padding
        self.gap = gap
    }

    /// 카드가 없을 때의 창 크기.
    public var idleWindowSize: CGSize {
        CGSize(width: mascot + padding * 2, height: mascot + padding * 2)
    }

    /// 창 안에서 마스코트의 왼쪽 아래 모서리.
    public func mascotOffset(windowSize: CGSize, placement: Placement) -> CGPoint {
        CGPoint(
            x: placement.growsLeft ? windowSize.width - padding - mascot : padding,
            y: placement.growsUp ? padding : windowSize.height - padding - mascot)
    }

    /// 마스코트를 이 자리에 두려면 창을 어디에 놓아야 하는가.
    public func windowOrigin(
        mascotOrigin: CGPoint, windowSize: CGSize, placement: Placement
    ) -> CGPoint {
        let offset = mascotOffset(windowSize: windowSize, placement: placement)
        return CGPoint(x: mascotOrigin.x - offset.x, y: mascotOrigin.y - offset.y)
    }

    /// 지금 창에서 마스코트가 실제로 앉아 있는 자리.
    public func mascotOrigin(windowFrame: CGRect, placement: Placement) -> CGPoint {
        let offset = mascotOffset(windowSize: windowFrame.size, placement: placement)
        return CGPoint(x: windowFrame.origin.x + offset.x, y: windowFrame.origin.y + offset.y)
    }

    /// 마스코트 사각형 — 방향 판정에 쓴다.
    public func mascotRect(windowFrame: CGRect, placement: Placement) -> CGRect {
        CGRect(
            origin: mascotOrigin(windowFrame: windowFrame, placement: placement),
            size: CGSize(width: mascot, height: mascot))
    }
}
