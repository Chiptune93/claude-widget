## macOS — `Askbox-{version}-macos-arm64.zip`

Apple Silicon(arm64) 전용 · ad-hoc 서명 · 공증 없음

1. zip 을 풀고 `Askbox.app` 을 **응용 프로그램 폴더로 먼저 옮긴다.** 다운로드 폴더에서 바로 열면 로그인 자동 실행이 제대로 걸리지 않을 수 있다.
2. 앱을 열면 「확인되지 않은 개발자」 경고가 뜬다 — **완료**를 누른다.
3. 시스템 설정 › 개인정보 보호 및 보안 맨 아래의 **「그래도 열기」** → 다시 **열기**.

- **Intel 맥에서는 돌지 않는다.** 그때는 소스 빌드(`cd MACs && make setup`, Xcode 16+ 필요)를 쓴다.
- **Claude Code 전용이다.** tmux 안에서 Claude Code 를 실행해야 위젯이 질문을 잡는다.
- 알림 훅은 들어 있지 않다. 질문은 15초 보조 스캔으로 찾는다.
- 설정·기록은 `~/Library/Application Support/Askbox` 에 있다.

체크섬은 각 파일 옆의 `.sha256` 에 있다.
