import SwiftUI
import AskCore

/// 지금 답을 기다리는 한 건.
///
/// **초점은 실행될 명령 한 줄이다.** 제목(`Bash command`)도 질문
/// (`Do you want to proceed?`)도 아니다 — 사용자가 고르는 근거는 그 줄뿐이라,
/// 크기·무게·주변 여백을 전부 거기에 준다. 나머지는 의도적으로 강등한다.
struct CardView: View {
    var isBusy: Bool = false
    var maximumHeight: CGFloat = 480
    let request: AskRequest
    let waitingCount: Int
    let stealsFocus: Bool
    /// 끌기 손잡이를 얹을지. 렌더 검증에서는 끈다(위 `menu` 와 같은 이유).
    var draggable: Bool = true
    let onChoose: (PromptParse.Option) -> Void
    /// 글자로 답한다 — 어느 자리에 무엇을 쓸지.
    let onType: (PromptParse.Option, String) -> Void
    let onCancel: () -> Void
    /// 여러 개를 고르는 문항 — 체크돼 있어야 할 번호들로 맞추고 넘어간다.
    var onCheck: (Set<Int>) -> Void = { _ in }

    /// 지금 글자를 받고 있는 자리. **카드가 들고 있는다** — 보내고 나면 카드가
    /// 통째로 사라지므로 더 오래 살 이유가 없다.
    @State private var typingInto: PromptParse.Option?
    @State private var typed: String = ""
    @State private var pendingOption: Int?
    /// 여러 개를 고르는 문항에서 **카드에서만** 바꾼 체크. `nil` 이면 화면을 따른다.
    /// 토글마다 보내지 않는다 — 번호 키 여러 개를 한 번에 보내면 사라지고(실측),
    /// 보낼 때마다 화면이 흔들린다. 「다음」 · 「제출」 을 누를 때 한 번에 맞춘다.
    @State private var checkedDraft: Set<Int>?

    /// 내용이 제 높이대로 서면 몇 pt 인가. 재기 전에는 `nil`.
    @State private var contentHeight: CGFloat?

    var body: some View {
        // **높이를 직접 정한다.** `ViewThatFits` 는 받은 높이 안에 들어가는지로 고르는데,
        // 창이 내용에 맞춰 자라는 패널이라 그 판정이 흔들렸다 — 짧은 질문에도 상한 높이의
        // 스크롤 판이 골라져 카드가 마스코트를 덮었다(실측 2026-09-29, 0.1.2).
        Group {
            if let contentHeight, contentHeight > maximumHeight {
                ScrollView(.vertical) { measuredContent }
                    .frame(height: maximumHeight)
            } else {
                measuredContent
            }
        }
        .background(Design.base)
        .clipShape(RoundedRectangle(cornerRadius: Design.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Design.radiusCard, style: .continuous)
                .strokeBorder(Design.borderStrong, lineWidth: 1)
        )
        .frame(width: 420)
        .onChange(of: request.prompt) { old, new in
            if !old.isSameQuestion(as: new) {
                typingInto = nil
                typed = ""
                pendingOption = nil
                checkedDraft = nil
            }
        }
    }

    private var measuredContent: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                }
            }
            .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            origin
            Divider().overlay(Design.border)
            command
            Divider().overlay(Design.border)
            options
            footer
        }
    }

    // MARK: - 어느 페인이 묻는가

    /// 페인이 열 개 넘게 도는 것이 전제라, **어디서 온 물음인지가 두 번째로
    /// 중요한 정보**다. 이게 없으면 사용자는 맞는 답을 엉뚱한 세션에 준다.
    private var origin: some View {
        HStack(spacing: Design.gapTight) {
            Circle()
                .fill(Design.waiting)
                .frame(width: 6, height: 6)
            Text(request.pane.displayName)
                .font(Design.label)
                .foregroundStyle(Design.primary)
                .lineLimit(1)
                .truncationMode(.head)
            if request.pane.isWorktree {
                Text("worktree")
                    .font(Design.meta)
                    .foregroundStyle(Design.tertiary)
                    .padding(.horizontal, Design.gapMicro + 2)
                    .padding(.vertical, 1)
                    .background(Design.inset, in: Capsule())
            }
            if let form = request.prompt.form?.label {
                // **여러 질문짜리 폼이면 몇 번째인지 말한다.** 안 그러면 사용자는
                // 끝없이 이어지는 별개의 물음으로 읽는다.
                Text(form)
                    .font(Design.meta)
                    .foregroundStyle(Design.tertiary)
                    .padding(.horizontal, Design.gapMicro + 2)
                    .padding(.vertical, 1)
                    .background(Design.inset, in: Capsule())
            }
            Spacer(minLength: Design.gapTight)
            if waitingCount > 0 {
                Text("+\(waitingCount) 대기")
                    .font(Design.meta)
                    .monospacedDigit()
                    .foregroundStyle(Design.waiting)
            }
            Text(request.pane.id)
                .font(Design.meta)
                .monospaced()
                .foregroundStyle(Design.muted)
        }
        .padding(.horizontal, Design.gapSection)
        .padding(.vertical, Design.gap)
        // 카드도 머리말을 잡으면 끌린다 — 버튼이 없는 줄이라 뺏을 것이 없다.
        .overlay { if draggable { DragHandle() } }
    }

    // MARK: - 초점

    private var command: some View {
        VStack(alignment: .leading, spacing: Design.gapTight) {
            ForEach(Array(bodyLines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(index == 0 ? Design.command : Design.body)
                    .foregroundStyle(index == 0 ? Design.primary : Design.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if request.prompt.hiddenLineCount > 0 {
                // 덜어냈다는 사실을 말한다. 말하지 않으면 «이게 전부» 로 읽힌다.
                Text("도구 설명 \(request.prompt.hiddenLineCount)줄 생략 — 전문은 터미널에")
                    .font(Design.meta)
                    .foregroundStyle(Design.muted)
                    .padding(.top, Design.gapMicro)
            }
        }
        // 거터는 줄마다 붙이지 않고 **덩어리 하나에 한 번** 그린다.
        // 줄 단위로 붙이면 높이를 스스로 정하려 들어 본문이 서로 겹친다
        // (2026-09-21 실측: 명령이 3줄로 접히자 설명 줄이 그 위에 그려졌다).
        .padding(.leading, Design.gap + 2)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Design.borderStrong)
                .frame(width: 2)
        }
        .padding(.leading, Design.gapSection)
        // 오른쪽은 더 준다 — 긴 경로가 경계에 닿으면 «잘린 건가» 를 한 번 의심하게 된다.
        .padding(.trailing, Design.gapSection + Design.gapTight)
        .padding(.vertical, Design.gapSection)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Design.inset)
    }

    /// 본문이 비면 질문이라도 보여준다 — 빈 상자를 내보내지 않는다.
    private var bodyLines: [String] {
        let lines = request.prompt.body
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return lines.isEmpty ? [request.prompt.question] : lines
    }

    // MARK: - 고르기

    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Design.gapMicro) {
                Text(request.prompt.title)
                    .foregroundStyle(Design.secondary)
                Text(request.prompt.question)
                    .foregroundStyle(Design.tertiary)
            }
            .font(Design.meta)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Design.gapSection)
            .padding(.top, Design.gap)
            .padding(.bottom, Design.gapTight)

            if let multi = request.prompt.multiSelect {
                checklist(multi)
            } else if let target = typingInto {
                textEntry(for: target)
            } else {
                ForEach(request.prompt.options) { option in
                    OptionRow(option: option, numbered: request.prompt.isNumbered,
                              pending: pendingOption == option.number,
                              highlighted: pendingOption.map { $0 == option.number } ?? option.isSelected) {
                        if option.isTextInput {
                            typed = ""
                            typingInto = option
                        } else {
                            pendingOption = option.number
                            onChoose(option)
                        }
                    }
                }
            }
        }
        .padding(.bottom, Design.gapTight)
    }

    /// 화면에 그려진 체크.
    private var screenChecked: Set<Int> {
        Set(request.prompt.options.filter { $0.isChecked == true }.map(\.number))
    }

    /// 여러 개를 고르는 문항. 체크박스만 보인다 — `Chat about this` 같은 줄은
    /// 터미널에서 한다. 자유 입력은 이번 판에서 못 한다(동작을 아직 안 쟀다).
    @ViewBuilder
    private func checklist(_ multi: PromptParse.MultiSelect) -> some View {
        let checked = checkedDraft ?? screenChecked
        ForEach(request.prompt.options.filter { $0.isChecked != nil }) { option in
            if option.isTextInput {
                Text("글자 입력은 터미널에서 하세요")
                    .font(Design.meta)
                    .foregroundStyle(Design.muted)
                    .padding(.horizontal, Design.gapSection)
                    .padding(.vertical, Design.gapTight)
            } else {
                OptionRow(option: option, numbered: true, pending: false,
                          highlighted: checked.contains(option.number),
                          checked: checked.contains(option.number)) {
                    var next = checked
                    if !next.insert(option.number).inserted { next.remove(option.number) }
                    checkedDraft = next
                }
            }
        }
        HStack {
            Text(checked.isEmpty ? "고른 것이 없습니다" : "\(checked.count)개 골랐습니다")
                .font(Design.meta)
                .foregroundStyle(Design.tertiary)
            Spacer()
            Button(action: { onCheck(checked) }) {
                Text(multi.advanceLabel == "Submit" ? "제출" : "다음")
                    .font(Design.meta)
                    .foregroundStyle(Design.base)
                    .padding(.horizontal, Design.gapTight + 2)
                    .padding(.vertical, Design.gapMicro + 1)
                    .background(Design.waiting, in: RoundedRectangle(cornerRadius: Design.radiusRow))
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
        }
        .padding(.horizontal, Design.gapSection)
        .padding(.top, Design.gapTight)
    }

    /// 글자로 답하는 자리.
    ///
    /// 터미널에서는 커서를 그 줄에 올리고 바로 타이핑한다. 여기서도 같은 일을
    /// 하되, 보내는 것은 **한 번에** 한다 — 한 글자씩 보내면 그사이 화면이 바뀐다.
    private func textEntry(for option: PromptParse.Option) -> some View {
        VStack(alignment: .leading, spacing: Design.gapTight) {
            TextField("답을 쓰세요", text: $typed, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Design.body)
                .foregroundStyle(Design.primary)
                .lineLimit(1...4)
                .padding(.horizontal, Design.gapTight + 2)
                .padding(.vertical, Design.gapTight)
                .background(Design.inset, in: RoundedRectangle(cornerRadius: Design.radiusRow))
                .overlay(
                    RoundedRectangle(cornerRadius: Design.radiusRow)
                        .strokeBorder(Design.borderStrong, lineWidth: 1))
                .onSubmit { send(option) }

            HStack(spacing: Design.gapTight) {
                Button("돌아가기") { typingInto = nil }
                    .buttonStyle(.plain)
                    .font(Design.meta)
                    .foregroundStyle(Design.tertiary)
                Spacer()
                Button(action: { send(option) }) {
                    Text("보내기")
                        .font(Design.meta)
                        .foregroundStyle(canSend ? Design.base : Design.muted)
                        .padding(.horizontal, Design.gapTight + 2)
                        .padding(.vertical, Design.gapMicro + 1)
                        .background(
                            canSend ? Design.waiting : Design.raised,
                            in: RoundedRectangle(cornerRadius: Design.radiusRow))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }
        }
        .padding(.horizontal, Design.gap)
    }

    /// **빈 답은 보내지 않는다.** 실수로 확정되면 되돌릴 방법이 없다.
    private var canSend: Bool {
        !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send(_ option: PromptParse.Option) {
        guard canSend else { return }
        pendingOption = option.number
        onType(option, typed)
    }

    private var footer: some View {
        HStack {
            if stealsFocus {
                // 누르기 전에 안다 — 이 백엔드는 답할 때 터미널을 앞으로 끌어온다.
                Text("답하면 터미널 창이 앞으로 나옵니다")
                    .font(Design.meta)
                    .foregroundStyle(Design.waiting)
                Spacer()
            } else if request.prompt.canCancel {
                Button(action: onCancel) {
                    Text("Esc  취소")
                        .font(Design.meta)
                        .foregroundStyle(Design.tertiary)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, Design.gapSection)
        .padding(.bottom, Design.gap)
    }
}

/// 선택지 한 줄. 번호는 claude 화면과 **같은 숫자**다 — 터미널에서 쌓은 근육
/// 기억이 그대로 넘어온다.
private struct OptionRow: View {
    let option: PromptParse.Option
    /// 화면에 번호가 있는가. **없으면 숫자를 보여주지 않는다** — 터미널에 없는 숫자를
    /// 카드가 만들어 보여 주면, 그 숫자를 눌러도 아무 일이 없는데 사용자는 눌러 본다.
    let numbered: Bool
    let pending: Bool
    let highlighted: Bool
    /// 체크박스 선택지면 체크돼 있는가. 아니면 `nil`.
    var checked: Bool? = nil
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Design.gap) {
                Group {
                    if numbered {
                        Text("\(option.number)")
                    } else {
                        // 터미널이 커서로 가리키는 것과 같은 표시.
                        Text(highlighted ? "❯" : "·")
                    }
                }
                    .font(Design.badge)
                    .foregroundStyle(highlighted ? Design.base : Design.secondary)
                    .frame(width: 18, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: Design.radiusRow - 2, style: .continuous)
                            .fill(pending ? Design.primary : highlighted ? Design.waiting : Design.raised)
                    )
                if let checked {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(Design.body)
                        .foregroundStyle(checked ? Design.waiting : Design.tertiary)
                        .accessibilityLabel(checked ? "체크됨" : "체크 안 됨")
                }
                Text(option.isTextInput ? "글자로 답하기…" : option.label)
                    .font(Design.body)
                    .foregroundStyle(highlighted ? Design.primary : Design.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if pending {
                    Text("선택한 항목")
                        .font(Design.meta)
                        .foregroundStyle(Design.secondary)
                }
            }
            .padding(.horizontal, Design.gap)
            .padding(.vertical, Design.gapTight + 1)
            .background(
                RoundedRectangle(cornerRadius: Design.radiusRow, style: .continuous)
                    .fill(isHovering ? Design.raised : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .onHover { isHovering = $0 }
        .padding(.horizontal, Design.gap)
    }
}

/// 눌렀다는 걸 손이 안다. 0.97 아래로는 내리지 않는다 — 그 밑은 튕기는 느낌이 된다.
private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(
                .timingCurve(0.23, 1, 0.32, 1, duration: 0.12), value: configuration.isPressed)
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
