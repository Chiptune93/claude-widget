; electron-builder NSIS 에 끼워 넣는 조각 (package.json build.nsis.include).
;
; 제거할 때 **로그인 자동 실행 등록을 지운다.** 앱은 HKCU\...\Run 에 직접 쓰는데
; (app/login-item.js), 기본 제거기는 그것을 모른다 — 남겨 두면 로그인마다 없는 파일을
; 띄우려 드는 등록만 남는다. 복사 설치의 uninstall-app.ps1 이 하던 일이다.
;
; **업데이트 중에는 건드리지 않는다.** 새 버전을 깔 때도 옛 제거기가 돌기 때문에,
; 가리지 않으면 판올림마다 자동 실행이 풀린다.
; 설정·기록(%APPDATA%\Askbox)은 지우지 않는다 — deleteAppDataOnUninstall 도 끈 채 둔다.

!macro customUnInstall
  ${ifNot} ${isUpdated}
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Askbox"
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "electron.app.Askbox"
  ${endIf}
!macroend
