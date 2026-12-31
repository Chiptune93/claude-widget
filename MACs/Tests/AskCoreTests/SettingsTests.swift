import Testing
import Foundation
@testable import AskCore

@Suite("설정")
struct SettingsTests {

    private func decode(_ json: String) throws -> AskSettings {
        try JSONDecoder().decode(AskSettings.self, from: Data(json.utf8))
    }

    @Test("빠진 열쇠는 기본값으로 — 설정이 통째로 날아가지 않는다")
    func fillsMissingKeys() throws {
        let settings = try decode(#"{"backends":["kitty"]}"#)
        #expect(settings.backends == [.kitty])
        #expect(settings.pollInterval == AskSettings.default.pollInterval)
        #expect(settings.gifs.isEmpty)
    }

    @Test("모르는 백엔드 이름은 기본값으로 — 오타로 앱이 안 뜨면 안 된다")
    func fallsBackOnUnknownBackend() throws {
        #expect(try decode(#"{"backend":"warp"}"#).backends == [.tmux])
    }

    @Test("손으로 쓴 주기는 범위를 잡는다 — 0 이면 앱이 스스로를 멈춘다")
    func clampsInterval() throws {
        #expect(try decode(#"{"pollInterval":0}"#).pollInterval == 0.5)
        #expect(try decode(#"{"pollInterval":9999}"#).pollInterval == 30)
        #expect(try decode(#"{"pollInterval":3}"#).pollInterval == 3)
    }

    @Test("써서 다시 읽으면 같다")
    func roundTrips() throws {
        let original = AskSettings.default
            .settingGif("/tmp/a.gif", for: .idle)
            .settingGif("/tmp/b.gif", for: .asking)
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(AskSettings.self, from: data) == original)
    }

    @Test("빈 경로는 지정 안 함과 같다 — 빈 칸이 «있음» 으로 저장되지 않게")
    func treatsEmptyAsUnset() {
        let settings = AskSettings.default.settingGif("", for: .idle)
        #expect(settings.gif(for: .idle) == nil)
        let cleared = AskSettings.default.settingGif("/tmp/a.gif", for: .idle).settingGif(nil, for: .idle)
        #expect(cleared.gif(for: .idle) == nil)
    }
}

@Suite("위젯 상태")
struct WidgetStateTests {

    @Test("기다리는 건수가 상태를 정한다")
    func derivesFromCount() {
        #expect(WidgetState.of(waiting: 0) == .idle)
        #expect(WidgetState.of(waiting: 1) == .asking)
        #expect(WidgetState.of(waiting: 2) == .queued)
        #expect(WidgetState.of(waiting: 9) == .queued)
    }
}

@Suite("백엔드를 여럿 고른다 — 이 기계의 모든 터미널")
struct MultiBackendSettingsTests {

    private func decode(_ json: String) throws -> AskSettings {
        try JSONDecoder().decode(AskSettings.self, from: Data(json.utf8))
    }

    @Test("여러 개를 담는다")
    func holdsSeveral() throws {
        let settings = try decode(#"{"backends":["tmux","terminal-app"]}"#)
        #expect(settings.backends == [.tmux, .terminalApp])
    }

    @Test("옛 설정(backend 하나)은 그대로 이어받는다 — 쓰던 사람의 선택이 사라지면 안 된다")
    func migratesLegacySingle() throws {
        let settings = try decode(#"{"backend":"kitty"}"#)
        #expect(settings.backends == [.kitty])
    }

    @Test("아무것도 없으면 tmux 하나 — 가장 넓게 덮는 것이 기본이다")
    func defaultsToTmux() throws {
        #expect(try decode("{}").backends == [.tmux])
    }

    @Test("모르는 이름은 버리되 나머지는 산다")
    func dropsUnknownOnly() throws {
        #expect(try decode(#"{"backends":["tmux","warp"]}"#).backends == [.tmux])
    }

    @Test("전부 모르는 이름이면 기본으로 — 빈 목록이면 아무것도 못 본다")
    func fallsBackWhenEmpty() throws {
        #expect(try decode(#"{"backends":["warp","ghostty"]}"#).backends == [.tmux])
    }

    @Test("켜고 끄기")
    func toggles() {
        let both = AskSettings.default.settingBackend(.terminalApp, enabled: true)
        #expect(both.backends == [.tmux, .terminalApp])
        let one = both.settingBackend(.tmux, enabled: false)
        #expect(one.backends == [.terminalApp])
        // **마지막 하나는 끄지 못한다** — 다 끄면 위젯이 아무것도 보지 못한다.
        #expect(one.settingBackend(.terminalApp, enabled: false).backends == [.terminalApp])
    }

    @Test("써서 다시 읽으면 같다")
    func roundTrips() throws {
        let original = AskSettings.default.settingBackend(.iterm2, enabled: true)
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(AskSettings.self, from: data).backends == original.backends)
    }
}
