import SwiftUI
import AppKit

/// 마스코트 위의 손. **끌기와 오른쪽 메뉴를 AppKit 층에서 직접 받는다.**
///
/// 둘 다 SwiftUI 로는 이 창에서 제대로 동작하지 않는다:
/// - `.contextMenu` — 테두리 없는 `nonactivatingPanel` + `.accessory` 앱에서 안 뜬다.
/// - 창 끌기 — `isMovableByWindowBackground` 는 **아무 뷰도 안 잡은 자리**에서만 먹는다.
///   마스코트 위는 이미지가 덮고 있어 그 조건이 깨지고, 카드 쪽은 버튼과 선택 가능한
///   텍스트가 끌기를 먹는다.
///
/// `performDrag(with:)` 는 AppKit 이 끌기 루프를 돌려 주므로 **모니터 경계를 그냥
/// 넘어간다** — 좌표를 직접 계산하면 화면마다 배율이 달라 어긋나는 자리다.
struct MascotInteraction: NSViewRepresentable {
    let menu: () -> NSMenu

    func makeNSView(context: Context) -> HandView {
        let view = HandView()
        view.menuBuilder = menu
        return view
    }

    func updateNSView(_ view: HandView, context: Context) {
        view.menuBuilder = menu
    }

    final class HandView: NSView {
        var menuBuilder: (() -> NSMenu)?

        override var isOpaque: Bool { false }

        /// 마스코트 위의 클릭은 **전부** 이 뷰가 받는다. 마스코트에는 누를 것이
        /// 없으므로 아래로 흘려보낼 이유가 없고, 그래야 어디를 잡아도 끌린다.
        override func hitTest(_ point: NSPoint) -> NSView? {
            bounds.contains(convert(point, from: superview)) ? self : nil
        }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) {
                // 트랙패드만 쓰는 사람에게는 ctrl+클릭이 기본 우클릭이다.
                popUp(event)
                return
            }
            // 여기서 반환될 때까지 AppKit 이 끌기를 맡는다. 움직이지 않고 떼면
            // 그냥 클릭이라 아무 일도 없다 — 별도 분기가 필요 없다.
            window?.performDrag(with: event)
        }

        override func rightMouseDown(with event: NSEvent) {
            popUp(event)
        }

        private func popUp(_ event: NSEvent) {
            guard let menu = menuBuilder?() else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }

        /// 마스코트 위에서는 손 모양으로 — 잡을 수 있다는 것을 커서가 말한다.
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }
    }
}

/// 카드에서 끌 수 있는 자리(머리말·바닥). 버튼과 텍스트가 끌기를 먹어서
/// 카드 위쪽은 잡아도 안 움직이는데, 그게 «고정된 것 같다» 는 인상을 만든다.
struct DragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {}

    final class HandleView: NSView {
        override var isOpaque: Bool { false }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }
    }
}
