/// 지원하는 연결 방식 중 설치된 항목과 사용자의 기존 선택을 제공한다.
public enum TerminalDiscovery {
    public static func options(installed: [TerminalBackendKind: Bool],
                               selected: Set<TerminalBackendKind>) -> [TerminalBackendKind] {
        TerminalBackendKind.allCases.filter { installed[$0] == true || selected.contains($0) }
    }

    public static func isInstalled(_ kind: TerminalBackendKind,
                                   executableExists: (String) -> Bool,
                                   applicationExists: (String) -> Bool) -> Bool {
        guard executableExists(kind.rules.listPanes().executable) else { return false }
        switch kind {
        case .terminalApp: return applicationExists("com.apple.Terminal")
        case .iterm2: return applicationExists("com.googlecode.iterm2")
        case .tmux, .kitty: return true
        }
    }
}
