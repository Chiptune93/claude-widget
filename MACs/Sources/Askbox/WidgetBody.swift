import SwiftUI
import AskCore

/// 창 안쪽 전부. **마스코트는 오른쪽 아래에 고정되고 카드가 그 위로 자란다** —
/// 창이 화면 오른쪽 아래에 사니까, 자라는 방향이 화면 밖을 향하면 안 된다.
struct WidgetBody: View {
    var isBusy: Bool = false
    var maximumCardHeight: CGFloat = 480
    let state: WidgetState
    let request: AskRequest?
    let waitingCount: Int
    let gifPath: String?
    /// 이 백엔드로 답하면 터미널 창이 앞으로 나오는가.
    let stealsFocus: Bool
    /// 카드가 마스코트의 어느 쪽으로 자라는가. 화면 구석마다 달라진다.
    let placement: Placement
    /// 우클릭 메뉴. **`nil` 이면 손잡이를 얹지 않는다** — `ImageRenderer` 는
    /// AppKit 뷰를 그리지 못해 「이미지 없음」 사각형으로 마스코트를 덮어 버린다
    /// (실측 2026-09-21: 이것 때문에 GIF 가 깨진 줄 알고 추출 코드를 두 번 갈아엎었다).
    let menu: (() -> NSMenu)?
    let onChoose: (PromptParse.Option) -> Void
    let onType: (PromptParse.Option, String) -> Void
    let onCancel: () -> Void
    var onCheck: (Set<Int>) -> Void = { _ in }

    var body: some View {
        VStack(alignment: placement.growsLeft ? .trailing : .leading, spacing: Design.gap) {
            // 위로 자라면 카드가 먼저(위), 아래로 자라면 마스코트가 먼저.
            if placement.growsUp {
                card
                mascot
            } else {
                mascot
                card
            }
        }
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.18), value: request?.id)
    }

    @ViewBuilder
    private var card: some View {
        if let request {
            CardView(
                isBusy: isBusy,
                maximumHeight: maximumCardHeight,
                request: request,
                waitingCount: waitingCount,
                stealsFocus: stealsFocus,
                draggable: menu != nil,
                onChoose: onChoose,
                onType: onType,
                onCancel: onCancel,
                onCheck: onCheck)
            .id(request.id)
            .opacity(isBusy ? 0 : 1)
            .frame(height: isBusy ? 0 : nil)
            .clipped()
            .accessibilityHidden(isBusy)
            .allowsHitTesting(!isBusy)
            .transition(
                .opacity.combined(
                    with: .scale(
                        scale: 0.97,
                        anchor: placement.growsUp
                            ? (placement.growsLeft ? .bottomTrailing : .bottomLeading)
                            : (placement.growsLeft ? .topTrailing : .topLeading))))
        }
    }

    private var mascot: some View {
        Mascot(
            state: WidgetStateVisual(
                state: state, count: waitingCount + (request == nil ? 0 : 1)),
            gifPath: gifPath)
        .overlay {
            if let menu { MascotInteraction(menu: menu) }
        }
        // **카드가 커져도 마스코트는 줄지 않는다.** 여기가 설정·종료로 들어가는 문이다.
        .fixedSize()
        .layoutPriority(1)
    }
}

/// **자리를 비운 사이 지나간 것들.**
///
/// 폴링은 앱이 떠 있을 때만 돈다. 꺼져 있던 구간은 훅이 남긴 기록이 유일한 단서고,
/// 그걸 안 읽으면 그 시간 동안 무엇이 막혀 있었는지 **영영 모른다** — 이 앱이
/// 막으려는 바로 그 일이다.
struct MissedNoticeView: View {
    let records: [SpoolRecord]
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Design.gapTight) {
            HStack(spacing: Design.gapTight) {
                Circle().fill(Design.waiting).frame(width: 6, height: 6)
                Text(Spool.summary(count: records.count) ?? "")
                    .font(Design.label)
                    .foregroundStyle(Design.primary)
                Spacer(minLength: Design.gapTight)
                Button(action: onDismiss) {
                    Text("확인")
                        .font(Design.meta)
                        .foregroundStyle(Design.secondary)
                        .padding(.horizontal, Design.gapTight)
                        .padding(.vertical, 2)
                        .background(Design.raised, in: RoundedRectangle(cornerRadius: Design.radiusRow))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // 어디였는지까지 말한다 — 「3건」 만으로는 확인하러 갈 데를 모른다.
            ForEach(records.prefix(4), id: \.pane) { record in
                HStack(spacing: Design.gapTight) {
                    Text(record.displayName)
                        .font(Design.meta)
                        .foregroundStyle(Design.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Text(record.pane)
                        .font(Design.meta)
                        .monospaced()
                        .foregroundStyle(Design.muted)
                    Spacer(minLength: 0)
                }
            }
            if records.count > 4 {
                Text("외 \(records.count - 4)건")
                    .font(Design.meta)
                    .foregroundStyle(Design.muted)
            }
        }
        .padding(Design.gapSection)
        .frame(width: 320, alignment: .leading)
        .background(Design.base)
        .clipShape(RoundedRectangle(cornerRadius: Design.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Design.radiusCard, style: .continuous)
                .strokeBorder(Design.borderStrong, lineWidth: 1))
    }
}

/// 터미널을 볼 수 없을 때. **고칠 방법까지 말한다** — 「없습니다」 만으로는
/// 사용자가 할 수 있는 일이 없고, 아무 말도 안 하면 위젯이 죽은 줄도 모른다.
struct BackendNoticeView: View {
    let notice: (title: String, detail: String)
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Design.gapTight) {
            HStack(spacing: Design.gapTight) {
                Circle().fill(Design.waiting).frame(width: 6, height: 6)
                Text(notice.title)
                    .font(Design.label)
                    .foregroundStyle(Design.primary)
                Spacer(minLength: Design.gapTight)
                Button(action: onDismiss) {
                    Text("확인")
                        .font(Design.meta)
                        .foregroundStyle(Design.secondary)
                        .padding(.horizontal, Design.gapTight)
                        .padding(.vertical, 2)
                        .background(Design.raised, in: RoundedRectangle(cornerRadius: Design.radiusRow))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(notice.detail)
                .font(Design.meta)
                .foregroundStyle(Design.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Design.gapSection)
        .frame(width: 300, alignment: .leading)
        .background(Design.base)
        .clipShape(RoundedRectangle(cornerRadius: Design.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Design.radiusCard, style: .continuous)
                .strokeBorder(Design.borderStrong, lineWidth: 1))
    }
}

/// 창 전체의 루트. **반드시 진짜 `View` 여야 한다.**
///
/// 처음엔 델리게이트의 함수가 만든 뷰 값을 `AnyView` 로 감싸 호스팅했는데,
/// 그러면 그 함수는 **생성 시점에 한 번만** 평가된다 — `@Observable` 추적은
/// `body` 안에서 읽은 것만 걸리므로, 모델이 바뀌어도 화면이 그대로다.
/// 카드가 떠도 위젯이 안 변하는 상태가 되고, 그건 이 앱이 하는 일 전부다.
struct WidgetRoot: View {
    @Bindable var model: AskModel
    @Bindable var store: SettingsStore
    @Bindable var panel: PanelState
    let menu: () -> NSMenu

    var body: some View {
        VStack(alignment: panel.placement.growsLeft ? .trailing : .leading, spacing: Design.gap) {
            if let error = model.actionError {
                Text(error)
                    .font(Design.meta)
                    .foregroundStyle(Design.waiting)
                    .frame(width: 420, alignment: .leading)
            }
            if let error = model.recordError ?? store.saveError {
                Text(error)
                    .font(Design.meta)
                    .foregroundStyle(Design.waiting)
                    .frame(width: 420, alignment: .leading)
            }
            // 말썽인 터미널을 **각각** 말한다 — 여럿을 보고 있으면 어느 쪽이
            // 막혔는지가 곧 할 일이다.
            ForEach(model.visibleTroubles) { trouble in
                if let notice = trouble.health.notice(for: trouble.kind) {
                    BackendNoticeView(notice: notice) { model.dismissTrouble(trouble.kind) }
                }
            }
            if !model.visibleTroubles.isEmpty, let last = model.lastSuccessfulScan {
                Text("마지막 정상 관측: \(last.formatted(date: .omitted, time: .standard))")
                    .font(Design.meta)
                    .foregroundStyle(Design.tertiary)
            }
            if !model.missed.isEmpty {
                MissedNoticeView(records: model.missed) { model.dismissMissed() }
            }
            let shownRequest = model.queue.front
            WidgetBody(
                isBusy: model.isSending,
                maximumCardHeight: panel.maximumCardHeight,
                state: model.state,
                request: shownRequest,
                waitingCount: model.queue.waitingCount,
                gifPath: DefaultMascot.resolve(store.settings.gif(for: model.state), for: model.state),
                stealsFocus: model.sendStealsFocus,
                placement: panel.placement,
                menu: menu,
                onChoose: { option in
                    if let shownRequest { model.answer(shownRequest, option: option) }
                },
                onType: { option, text in
                    if let shownRequest {
                        model.answer(shownRequest, option: option, text: text)
                    }
                },
                onCancel: {
                    if let shownRequest { model.cancel(shownRequest) }
                },
                onCheck: { checked in
                    if let shownRequest { model.answer(shownRequest, checked: checked) }
                })
                .allowsHitTesting(!model.isSending)
            if model.isSending {
                Text(shownRequest.map { model.queue.isTransitioning($0.id) } == true
                     ? "응답 확인 중…" : "입력 전송 중…")
                    .font(Design.meta)
                    .foregroundStyle(Design.secondary)
            }
        }
        .padding(Design.gap)
    }
}

/// 창 배치 상태. 사용자가 위젯을 옮기면 바뀌고, 그때마다 카드가 자라는 방향이 달라진다.
@MainActor
@Observable
final class PanelState {
    var placement = Placement(growsLeft: true, growsUp: true)
    var maximumCardHeight: CGFloat = 480
}
