import Testing
@testable import AskCore

@Suite("설치된 터미널 목록")
struct TerminalDiscoveryTests {
    @Test("설치된 항목과 기존 선택만 표시한다")
    func visibleOptions() {
        let found: [TerminalBackendKind: Bool] = [.tmux: true, .terminalApp: true, .iterm2: false, .kitty: false]
        #expect(TerminalDiscovery.options(installed: found, selected: [.iterm2]) == [.tmux, .terminalApp, .iterm2])
        #expect(TerminalDiscovery.options(installed: [:], selected: []).isEmpty)
        #expect(TerminalDiscovery.options(installed: [.tmux: false], selected: [.tmux]) == [.tmux])
    }

    @Test("AppleScript 실행기만 있어도 앱이 없으면 미설치다")
    func appRequirement() {
        #expect(!TerminalDiscovery.isInstalled(.iterm2, executableExists: { _ in true }, applicationExists: { _ in false }))
        #expect(TerminalDiscovery.isInstalled(.terminalApp, executableExists: { _ in true }, applicationExists: { $0 == "com.apple.Terminal" }))
        #expect(TerminalDiscovery.isInstalled(.tmux, executableExists: { $0 == "tmux" }, applicationExists: { _ in false }))
        #expect(!TerminalDiscovery.isInstalled(.kitty, executableExists: { _ in false }, applicationExists: { _ in true }))
    }
}
