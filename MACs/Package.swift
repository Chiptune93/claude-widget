// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Askbox",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "claude-widget", targets: ["Askbox"])],
    targets: [
        // 순수 규칙만. 화면 파싱·spool 해석·tmux 명령 조립은 전부 여기서 하고
        // 실행(프로세스·파일·UI)은 앱이 한다 — 그래야 테스트가 붙는다.
        .target(name: "AskCore"),
        .executableTarget(
            name: "Askbox",
            dependencies: ["AskCore"],
            // 함께 싣고 다니는 기본 마스코트. 사용자가 아무것도 안 골라도 얼굴이 있다.
            resources: [.copy("Mascots")],
            // AppKit 델리게이트 콜백이 Swift 6 strict concurrency 와 부딪혀
            // 앱 타깃만 v5 로 둔다. 규칙이 사는 코어는 v6 유지.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "AskCoreTests",
            dependencies: ["AskCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
