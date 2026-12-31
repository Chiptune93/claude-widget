import Testing
import Foundation
import CoreGraphics
@testable import AskCore

/// 좌표계는 AppKit — 원점 왼쪽 **아래**, y 가 위로 자란다.
@Suite("배치 — 카드가 자라는 방향")
struct PlacementTests {

    private let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)

    @Test("오른쪽 아래에 두면 카드는 왼쪽 위로 자란다")
    func bottomRight() {
        let placement = Placement(mascot: CGRect(x: 2400, y: 40, width: 72, height: 72), screen: screen)
        #expect(placement.growsLeft)
        #expect(placement.growsUp)
    }

    @Test("왼쪽 아래면 오른쪽 위로")
    func bottomLeft() {
        let placement = Placement(mascot: CGRect(x: 40, y: 40, width: 72, height: 72), screen: screen)
        #expect(placement.growsLeft == false)
        #expect(placement.growsUp)
    }

    @Test("왼쪽 위면 오른쪽 아래로 — 안 그러면 카드가 화면 위로 잘린다")
    func topLeft() {
        let placement = Placement(mascot: CGRect(x: 40, y: 1330, width: 72, height: 72), screen: screen)
        #expect(placement.growsLeft == false)
        #expect(placement.growsUp == false)
    }

    @Test("오른쪽 위면 왼쪽 아래로")
    func topRight() {
        let placement = Placement(mascot: CGRect(x: 2400, y: 1330, width: 72, height: 72), screen: screen)
        #expect(placement.growsLeft)
        #expect(placement.growsUp == false)
    }

    @Test("음수 좌표 화면(왼쪽에 붙은 보조 모니터)에서도 같은 규칙")
    func negativeCoordinateScreen() {
        let left = CGRect(x: -2560, y: 0, width: 2560, height: 1440)
        let placement = Placement(mascot: CGRect(x: -200, y: 40, width: 72, height: 72), screen: left)
        #expect(placement.growsLeft)  // 그 화면의 오른쪽 절반이다
        #expect(placement.growsUp)
    }
}

@Suite("배치 — 마스코트를 제자리에 붙잡아 두기")
struct PlacementGeometryTests {

    private let metrics = PanelMetrics(mascot: 72, padding: 12, gap: 12)

    /// 카드가 생겨 창이 커져도 **마스코트는 한 픽셀도 움직이면 안 된다** —
    /// 사용자가 둔 자리가 거기다.
    @Test("창이 커져도 마스코트 자리는 그대로")
    func mascotStaysPut() {
        let placement = Placement(growsLeft: true, growsUp: true)
        let mascotOrigin = CGPoint(x: 2400, y: 40)

        let small = metrics.windowOrigin(
            mascotOrigin: mascotOrigin, windowSize: CGSize(width: 96, height: 96),
            placement: placement)
        let large = metrics.windowOrigin(
            mascotOrigin: mascotOrigin, windowSize: CGSize(width: 468, height: 580),
            placement: placement)

        // 창 크기가 달라도 되짚은 마스코트 자리는 같아야 한다.
        #expect(
            metrics.mascotOrigin(
                windowFrame: CGRect(origin: small, size: CGSize(width: 96, height: 96)),
                placement: placement) == mascotOrigin)
        #expect(
            metrics.mascotOrigin(
                windowFrame: CGRect(origin: large, size: CGSize(width: 468, height: 580)),
                placement: placement) == mascotOrigin)
    }

    @Test("네 방향 전부 왕복한다")
    func roundTripsAllCorners() {
        let mascotOrigin = CGPoint(x: 500, y: 300)
        let size = CGSize(width: 468, height: 580)
        for growsLeft in [true, false] {
            for growsUp in [true, false] {
                let placement = Placement(growsLeft: growsLeft, growsUp: growsUp)
                let origin = metrics.windowOrigin(
                    mascotOrigin: mascotOrigin, windowSize: size, placement: placement)
                let back = metrics.mascotOrigin(
                    windowFrame: CGRect(origin: origin, size: size), placement: placement)
                #expect(back == mascotOrigin, "방향 \(growsLeft)/\(growsUp) 에서 어긋남")
            }
        }
    }

    @Test("마스코트만 있을 때 창은 마스코트 + 패딩")
    func idleWindowSize() {
        #expect(metrics.idleWindowSize == CGSize(width: 96, height: 96))
    }
}

@Suite("배치 — 화면 밖으로 나가지 않게")
struct PlacementClampTests {

    private let screens = [
        CGRect(x: 0, y: 0, width: 2560, height: 1440),
        CGRect(x: -2560, y: 0, width: 2560, height: 1440),
        CGRect(x: 2560, y: 0, width: 1728, height: 1117),
    ]

    @Test("어느 화면에든 걸쳐 있으면 그대로 둔다 — 모니터가 여럿인 게 정상이다")
    func keepsValidPositions() {
        #expect(Placement.screen(containing: CGPoint(x: 100, y: 100), in: screens) != nil)
        #expect(Placement.screen(containing: CGPoint(x: -1000, y: 700), in: screens) != nil)
        #expect(Placement.screen(containing: CGPoint(x: 3000, y: 500), in: screens) != nil)
    }

    @Test("어느 화면에도 없으면 nil — 모니터를 뗀 자리를 그대로 복원하면 안 된다")
    func rejectsOffscreen() {
        #expect(Placement.screen(containing: CGPoint(x: 9999, y: 9999), in: screens) == nil)
        #expect(Placement.screen(containing: CGPoint(x: 0, y: -500), in: screens) == nil)
    }
}

@Suite("자리 판정은 화면 전체 기준")
struct PlacementScreenFrameTests {

    /// 실측 2026-09-21: `visibleFrame` 으로 재는 바람에 Dock 위에 둔 자리가
    /// 버려지고 재시작마다 기본 구석으로 튕겼다. 자유롭게 옮기라고 해 놓고
    /// 「작업 영역」 밖이라고 물리면 앞뒤가 안 맞는다.
    @Test("Dock 이 가리는 아래쪽도 유효한 자리다")
    func dockAreaIsValid() {
        let full = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let visible = CGRect(x: 0, y: 70, width: 2560, height: 1345)  // Dock 만큼 잘린 영역
        let nearBottom = CGPoint(x: 1840, y: 48)

        #expect(Placement.screen(containing: nearBottom, in: [full]) != nil)
        #expect(Placement.screen(containing: nearBottom, in: [visible]) == nil)
    }
}
