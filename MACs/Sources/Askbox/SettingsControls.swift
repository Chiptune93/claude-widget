import SwiftUI
import AskCore

/// 설정 화면이 쓰는 조각들. **버튼은 한 가지 모양뿐이다** — 「고르기」·「열기」가
/// 저마다 다른 옷을 입으면 어느 것이 주된 동작인지 읽히지 않는다.
struct SettingsButton: View {
    let title: String
    var prominent: Bool = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Design.meta)
                // 단추 글자는 접히면 안 된다 — 「지우기」가 「지우 / 기」로 깨졌다(실측).
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(prominent ? Design.primary : Design.secondary)
                .padding(.horizontal, Design.gapTight + 2)
                .padding(.vertical, Design.gapMicro + 1)
                .background(
                    RoundedRectangle(cornerRadius: Design.radiusRow, style: .continuous)
                        .fill(isHovering ? Design.raised.opacity(1) : Design.raised.opacity(0.7))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Design.radiusRow, style: .continuous)
                        .strokeBorder(Design.border, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// 투명도를 보이려고 까는 바둑판. **미리보기는 실제로 보일 모습이어야 한다** —
/// 불투명한 바탕 위에 얹으면 그 바탕이 곧 배경이라 «투명하게 나온다» 를 알 수 없다.
struct CheckerBackground: View {
    /// 너무 크면 바둑판이 미리보기보다 눈에 띈다 — 투명하다는 사실만 전하면 된다.
    var square: CGFloat = 5

    var body: some View {
        Canvas { context, size in
            let columns = Int(ceil(size.width / square))
            let rows = Int(ceil(size.height / square))
            for row in 0..<rows {
                for column in 0..<columns {
                    let isDark = (row + column) % 2 == 0
                    let rect = CGRect(
                        x: CGFloat(column) * square, y: CGFloat(row) * square,
                        width: square, height: square)
                    context.fill(
                        Path(rect),
                        with: .color(isDark ? Design.inset : Design.base))
                }
            }
        }
    }
}

/// 켜고 끄는 칸. **라디오가 아니다** — 터미널은 여럿을 동시에 볼 수 있다.
struct CheckBox: View {
    let isOn: Bool
    let isEnabled: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .strokeBorder(
                isEnabled ? (isOn ? Design.primary : Design.borderStrong) : Design.border,
                lineWidth: 1.5)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(isOn && isEnabled ? Design.primary : .clear))
            .overlay {
                if isOn && isEnabled {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Design.base)
                }
            }
            .frame(width: 14, height: 14)
    }
}

/// 라디오 한 칸. 선택은 **흰색**으로 — 앰버는 「기다리는 중」 전용이다.
struct RadioDot: View {
    let isSelected: Bool
    let isEnabled: Bool

    var body: some View {
        Circle()
            .strokeBorder(
                isEnabled ? (isSelected ? Design.primary : Design.borderStrong) : Design.border,
                lineWidth: isSelected ? 4.5 : 1.5)
            .frame(width: 13, height: 13)
    }
}

/// 값의 성질을 한 단어로 말하는 꼬리표.
struct Chip: View {
    let text: String
    var tone: Color = Design.tertiary

    var body: some View {
        Text(text)
            .font(Design.meta)
            .foregroundStyle(tone)
            .padding(.horizontal, Design.gapMicro + 2)
            .padding(.vertical, 1)
            .background(Design.inset, in: Capsule())
    }
}
