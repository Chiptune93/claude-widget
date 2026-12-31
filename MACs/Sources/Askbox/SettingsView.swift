import SwiftUI
import AppKit
import AskCore

/// 설정 화면. **고른 것이 곧바로 파일에 남는다** — 「저장」 단추가 따로 없다.
struct SettingsView: View {
    @Bindable var store: SettingsStore
    var model: AskModel? = nil
    var onResetPosition: () -> Void = {}
    let onChange: () -> Void

    /// 로그인 항목 등록이 실패한 이유. **삼키지 않는다** — 토글만 돌아오고
    /// 아무 말이 없으면 사용자는 켜진 줄 안다.
    @State private var loginError: String?

    /// 어느 백엔드가 이 기기에 있는가. **본문에서 바로 재지 않는다** —
    /// kitty 조회는 로그인 셸을 띄우므로, 그리는 도중에 재면 설정 창이 처음 열릴 때
    /// 눈에 보이게 멈칫한다. 뒤에서 한 번 재서 채운다.
    @State private var isDetecting = false
    @State private var hasDetected = false
    @State private var installed: [TerminalBackendKind: Bool] = [:]

    /// 켜 둔 터미널에 **실제로 붙는가.** 위젯의 안내는 확인하면 사라지지만,
    /// 고장은 그대로다 — 사실이 남아 있을 자리가 여기다.
    @State private var reachable: [TerminalBackendKind: Bool] = [:]

    var body: some View {
        ScrollView { content }
            .frame(width: 460)
            .background(Design.base)
    }

    /// 스크롤 밖으로 뺀 이유는 검증 때문이다 — `ScrollView` 는 `ImageRenderer` 안에서
    /// 내용 크기를 잡지 못해 **빈 그림**이 나온다(실측). 화면 기록 권한이 없는 이 기기에서
    /// 설정 화면을 눈으로 볼 수 있는 유일한 길이 오프스크린 렌더다.
    var content: some View {
        VStack(alignment: .leading, spacing: 26) {
            terminalSection
            gifSection
            pollSection
            loginSection
            historySection
            diagnosticsSection
            footer
        }
        .padding(.horizontal, Design.gapSection + Design.gapMicro)
        .padding(.vertical, Design.gapSection + Design.gap)
        .frame(width: 460, alignment: .leading)
        .background(Design.base)
        .task { await measureAvailability() }
    }

    private var diagnosticsSection: some View {
        section("실행 상태", "현재 앱에서 관측한 정보입니다") {
            diagnosticRow("버전", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "개발 빌드")
            diagnosticRow("빌드 시각 (UTC)", Bundle.main.object(forInfoDictionaryKey: "AskboxBuildTimestamp") as? String ?? "개발 빌드 · 번들 정보 없음")
            diagnosticRow("훅 감시", watcherLabel)
            diagnosticRow("마지막 훅 수신", dateLabel(model?.lastHookReceived, empty: "미수신"))
            ForEach(TerminalBackendKind.allCases.filter(store.settings.backends.contains), id: \.self) { kind in
                diagnosticRow(kind.title, healthLabel(model?.backendHealth[kind]))
            }
            diagnosticRow("최근 캡처 실패", dateLabel(model?.lastCaptureFailure, empty: "관측된 실패 없음"))
            if let milliseconds = model?.lastScanMilliseconds, let model {
                diagnosticRow("최근 스캔", "\(model.lastScanPaneCount)개 · \(Int(milliseconds))ms · 누적 \(model.scanCount)회")
            }
            SettingsButton(title: "위젯 위치 초기화") { onResetPosition() }
            note("현재 마우스가 있는 화면의 기본 위치로 옮기고 저장합니다.")
        }
    }

    private var watcherLabel: String {
        switch model?.watcherState {
        case .watching: return "파일 변경 감시 중"
        case .recovering: return "감시 복구 대기 · 15초마다 확인"
        case .stopped, nil: return "중지됨"
        }
    }

    private func healthLabel(_ health: BackendHealth?) -> String {
        switch health {
        case .ok: return "연결됨"
        case .missing: return "실행 파일 없음"
        case .unreachable: return "연결 확인 실패"
        case .captureFailed: return "일부 화면 캡처 실패"
        case nil: return "미확인"
        }
    }

    private func dateLabel(_ date: Date?, empty: String) -> String {
        guard let date else { return empty }
        return date.formatted(date: .abbreviated, time: .standard)
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: Design.gap) {
            Text(title).font(Design.meta).foregroundStyle(Design.tertiary)
            Spacer(minLength: Design.gapTight)
            Text(value).font(Design.meta).foregroundStyle(Design.secondary)
                .multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }

    private func measureAvailability() async {
        guard !isDetecting else { return }
        isDetecting = true
        defer { isDetecting = false }
        let enabled = store.settings.backends
        let measured = await Task.detached {
            TerminalRunner.resetResolutionCache()
            let found = Dictionary(
                uniqueKeysWithValues: TerminalBackendKind.allCases.map {
                    ($0, TerminalRunner.isAvailable($0))
                })
            // **켜 둔 것만 붙어 본다.** 안 쓰는 터미널까지 재면 설정 창을 열 때마다
            // 쓰지도 않을 AppleScript 가 타임아웃을 기다린다.
            let live = Dictionary(
                uniqueKeysWithValues: enabled.filter { found[$0] == true }.map {
                    ($0, TerminalRunner.run($0.rules.listPanes()) != nil)
                })
            return (found, live)
        }.value
        guard !Task.isCancelled else { return }
        installed = measured.0
        hasDetected = true
        reachable = measured.1
    }

    // MARK: - 터미널

    private var terminalSection: some View {
        section("터미널", "이 Mac에서 감지된 연결 방식 중 사용할 항목을 켜세요") {
            VStack(spacing: 0) {
                ForEach(TerminalDiscovery.options(installed: installed,
                    selected: store.settings.backends), id: \.self) { backendRow($0) }
            }
            if isDetecting { note("설치된 터미널 확인 중…") }
            if hasDetected && !installed.values.contains(true) {
                note("지원하는 터미널을 찾지 못했습니다. 설치 후 다시 감지하세요.")
            }
            SettingsButton(title: "다시 감지") { Task { await measureAvailability() } }
                .disabled(isDetecting)
            note("자동으로 켜지는 항목은 없습니다. tmux · Terminal.app · iTerm2 · kitty를 지원합니다.")
        }
    }

    private func backendRow(_ kind: TerminalBackendKind) -> some View {
        let isSelected = store.settings.backends.contains(kind)
        // 찾지 못한 기존 선택도 사용자가 해제할 수 있어야 한다.
        let isInstalled = installed[kind] == true
        let canToggle = isSelected || isInstalled
        let stealsFocus = kind.rules.stealsFocusOnSend

        return Button {
            store.update { $0.settingBackend(kind, enabled: !isSelected) }
            onChange()
        } label: {
            HStack(spacing: Design.gap) {
                CheckBox(isOn: isSelected, isEnabled: canToggle)

                Text(kind.title)
                    .font(Design.label)
                    .foregroundStyle(isInstalled ? Design.primary : Design.muted)

                if !kind.isVerified { Chip(text: "미검증") }
                if hasDetected && !isInstalled { Chip(text: "찾지 못함", tone: Design.muted) }
                if isSelected, isInstalled, reachable[kind] == false {
                    Chip(text: "붙지 못함", tone: Design.waiting)
                }

                Spacer(minLength: Design.gapTight)

                // **모든 행이 자기 성질을 적는다.** 「포커스 유지」가 있는 행과 없는 행으로
                // 가르면, 가장 중요한 trade-off 가 침묵으로 전달된다.
                Text(stealsFocus ? "답하면 창이 앞으로" : "포커스 유지")
                    .font(Design.meta)
                    .foregroundStyle(
                        !isInstalled ? Design.muted
                            : (stealsFocus ? Design.waiting : Design.tertiary))
            }
            .padding(.vertical, Design.gapTight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canToggle || isDetecting)
    }

    // MARK: - GIF

    private var gifSection: some View {
        section("GIF", "상태마다 다른 그림을 쓸 수 있습니다") {
            VStack(spacing: Design.gapTight) {
                ForEach(WidgetState.allCases, id: \.self) { gifRow($0) }
            }
            note("고르지 않으면 앱에 포함된 기본 그림을 씁니다. 고른 파일이 사라져도 기본으로 돌아갑니다.")
        }
    }

    private func gifRow(_ state: WidgetState) -> some View {
        let chosen = store.settings.gif(for: state)
        let chosenReadable = chosen.map { GIFView.isReadable($0) } ?? false
        // 실제로 화면에 나올 그림 — 고른 것이 없거나 못 읽으면 기본으로 내려간다.
        let effective = DefaultMascot.resolve(chosen, for: state)

        return HStack(spacing: Design.gap) {
            Text(state.title)
                .font(Design.label)
                .foregroundStyle(Design.primary)
                .frame(width: 56, alignment: .leading)

            preview(path: effective, readable: effective != nil)

            Text(label(chosen: chosen, readable: chosenReadable))
                .font(Design.meta)
                .foregroundStyle(
                    chosen == nil ? Design.tertiary : (chosenReadable ? Design.secondary : Design.waiting))
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)

            SettingsButton(title: chosen == nil ? "고르기" : "바꾸기", prominent: chosen == nil) {
                choose(for: state)
            }

            // **자리를 비워 둔다.** 조건부로 나타났다 사라지면 행마다 폭이 달라져
            // 목록 전체가 흔들린다.
            Group {
                if chosen != nil {
                    SettingsButton(title: "기본으로") {
                        store.update { $0.settingGif(nil, for: state) }
                    }
                }
            }
            .frame(width: 64, alignment: .trailing)
        }
    }

    /// 미리보기는 **실제로 보일 모습**이어야 한다 — 위젯에서 투명하게 나오므로
    /// 여기서도 바둑판 위에 얹는다. 불투명한 바탕에 넣으면 그 바탕이 곧 배경이라
    /// 「투명하게 나온다」 를 확인할 수 없다.
    private func preview(path: String?, readable: Bool) -> some View {
        ZStack {
            CheckerBackground()
            if let path, readable {
                GIFView(path: path, size: 34)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: Design.radiusRow - 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Design.radiusRow - 2, style: .continuous)
                .strokeBorder(Design.border, lineWidth: 1))
    }

    /// **못 읽는 파일이면 그렇게 말한다.** 경로만 보여주면 사용자는 골랐다고 믿는다.
    /// 그리고 그때 실제로 나오는 것이 기본 그림이라는 사실도 함께 말한다.
    private func label(chosen: String?, readable: Bool) -> String {
        guard let chosen else { return "기본 그림 (앱에 포함)" }
        let name = (chosen as NSString).lastPathComponent
        return readable ? name : "\(name) — 읽을 수 없어 기본 그림을 씁니다"
    }

    private func choose(for state: WidgetState) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gif, .png, .image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "고르기"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.update { $0.settingGif(url.path, for: state) }
    }

    // MARK: - 주기

    private var pollSection: some View {
        section("대기 질문 확인 주기", "표시 중인 질문을 다시 확인하는 간격 · 전체 확인은 15초") {
            HStack(spacing: Design.gap) {
                Text("0.5초").font(Design.meta).foregroundStyle(Design.muted)
                Slider(
                    value: Binding(
                        get: { store.settings.pollInterval },
                        set: { value in
                            store.update { $0.settingPollInterval((value * 2).rounded() / 2) }
                            onChange()
                        }),
                    in: 0.5...10)
                Text("10초").font(Design.meta).foregroundStyle(Design.muted)
                Text(String(format: "%.1f초", store.settings.pollInterval))
                    .font(Design.label)
                    .monospacedDigit()
                    .foregroundStyle(Design.primary)
                    .frame(width: 46, alignment: .trailing)
            }
            note("짧을수록 빨리 잡지만 그만큼 자주 프로세스를 띄웁니다.")
        }
    }

    // MARK: - 로그인 항목

    private var loginSection: some View {
        section("로그인 시 자동 실행", LoginItem.state.summary) {
            HStack(spacing: Design.gap) {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { LoginItem.state == .enabled },
                        set: { on in loginError = LoginItem.setEnabled(on) }))
                    .labelsHidden()
                    .disabled(LoginItem.state == .unavailable)

                Text(LoginItem.state == .enabled ? "켜짐" : "꺼짐")
                    .font(Design.label)
                    .foregroundStyle(
                        LoginItem.state == .unavailable ? Design.muted : Design.primary)

                Spacer()

                if LoginItem.state == .needsApproval {
                    SettingsButton(title: "시스템 설정 열기", prominent: true) {
                        LoginItem.openSystemSettings()
                    }
                }
            }

            if let loginError {
                Text(loginError)
                    .font(Design.meta)
                    .foregroundStyle(Design.waiting)
                    .fixedSize(horizontal: false, vertical: true)
            } else if LoginItem.state == .unavailable {
                note("개발 빌드(.build)로 실행 중입니다 — `make install` 로 설치한 앱에서 켜세요.")
            }
        }
    }

    // MARK: - 기록

    /// **승인은 되돌리기 어려운 행위다.** 무엇을 언제 골랐는지 되짚을 수 없으면
    /// 위젯은 편하지만 무책임한 도구가 된다.
    private var historySection: some View {
        section("최근 기록", "위젯에서 답한 것과 자리를 비운 사이 지나간 것") {
            let entries = HistoryStore.recent(limit: 6)
            if entries.isEmpty {
                note("아직 기록이 없습니다.")
            } else {
                VStack(spacing: Design.gapMicro + 2) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        historyRow(entry)
                    }
                }
            }
            HStack {
                Spacer()
                SettingsButton(title: "전체 기록 보기") {
                    NSWorkspace.shared.activateFileViewerSelecting([AppFiles.history])
                }
            }
        }
    }

    private func historyRow(_ entry: ActivityEntry) -> some View {
        HStack(spacing: Design.gap) {
            Text(entry.kind.title)
                .font(Design.meta)
                .foregroundStyle(entry.kind == .missed ? Design.waiting : Design.tertiary)
                .frame(width: 32, alignment: .leading)
            Text(entry.place)
                .font(Design.meta)
                .foregroundStyle(Design.secondary)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(width: 110, alignment: .leading)
            Text(entry.choice ?? entry.question)
                .font(Design.meta)
                .foregroundStyle(entry.choice == nil ? Design.muted : Design.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(Self.time.string(from: entry.at))
                .font(Design.meta)
                .monospacedDigit()
                .foregroundStyle(Design.muted)
        }
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()

    // MARK: - 바닥

    /// 성격이 다른 마지막 블록이라 여기만 선을 긋는다.
    private var footer: some View {
        VStack(alignment: .leading, spacing: Design.gapTight) {
            Divider().overlay(Design.border)
            HStack(spacing: Design.gap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("설정 파일")
                        .font(Design.meta)
                        .foregroundStyle(Design.tertiary)
                    Text(SettingsStore.fileURL.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Design.muted)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                }
                Spacer(minLength: Design.gapTight)
                SettingsButton(title: "Finder에서 보기") {
                    NSWorkspace.shared.activateFileViewerSelecting([SettingsStore.fileURL])
                }
            }
        }
    }

    // MARK: - 조각

    /// 섹션은 **선이 아니라 여백과 제목 위계**로 나눈다.
    @ViewBuilder
    private func section<Content: View>(
        _ title: String, _ subtitle: String, @ViewBuilder _ content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Design.gap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Design.heading).foregroundStyle(Design.primary)
                Text(subtitle).font(Design.meta).foregroundStyle(Design.tertiary)
            }
            content()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Design.meta)
            .foregroundStyle(Design.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
