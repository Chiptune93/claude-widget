# claude-widget 지우기.
#
# **앱 폴더 안에 함께 복사된다** — 저장소가 없어도 지울 수 있어야 하고,
# 「설정 › 앱」 의 제거 단추가 이 파일을 부른다.
#
# 순서가 중요하다: **로그인 항목을 먼저 푼다.** 앱을 지운 뒤에 풀려고 하면 풀 수단이
# 사라져, 다음 로그인마다 없는 파일을 띄우려 드는 등록만 남는다(맥 판 make uninstall
# 이 같은 순서다).
$ErrorActionPreference = 'SilentlyContinue'

$target = Split-Path -Parent $MyInvocation.MyCommand.Path
$exe = Join-Path $target 'claude-widget.exe'

Write-Host '🧹 claude-widget 를 지웁니다'

# 1. 로그인 항목 — 앱이 아직 있을 때 스스로 풀게 한다.
if (Test-Path $exe) {
    Start-Process $exe -ArgumentList '--login-off' -Wait
}
# 앱이 못 풀었을 수도 있으니 등록 자리도 직접 본다.
foreach ($name in @('Askbox', 'electron.app.Askbox')) {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $value = (Get-ItemProperty -LiteralPath $key -Name $name).$name
    if ($value -eq $exe -or $value -eq ('"' + $exe + '"')) { Remove-ItemProperty -LiteralPath $key -Name $name }
}
Write-Host '  ✓ 로그인 자동 실행 해제'

# 2. 돌고 있으면 멈춘다 — 파일을 쥐고 있으면 못 지운다.
Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force
Start-Sleep -Milliseconds 900

# 3. 바로가기
foreach ($lnk in @(
    (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\claude-widget.lnk'),
    (Join-Path $env:USERPROFILE 'Desktop\claude-widget.lnk'))) {
    if (Test-Path $lnk) { Remove-Item $lnk -Force }
}
Write-Host '  ✓ 바로가기'

# 4. 설정 › 앱 목록
Remove-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Askbox' -Recurse -Force
Write-Host '  ✓ 앱 목록'

# 5. 앱 폴더. **설정과 기록은 지우지 않는다** — 다시 깔 때 그대로 쓰고,
#    무엇을 승인했는지의 기록을 제거가 말없이 없애 버리면 안 된다.
#    지우려면 %APPDATA%\Askbox 를 직접 지운다.
Write-Host "  · 설정·기록은 그대로 둡니다: $env:APPDATA\Askbox"

# 자기 자신이 이 폴더 안에 있으므로, 빠져나간 뒤 지우게 예약한다.
Start-Process powershell.exe -WindowStyle Hidden -ArgumentList @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command',
    "Start-Sleep -Seconds 2; Remove-Item -LiteralPath '$target' -Recurse -Force"
)
Write-Host "  ✓ 앱 폴더: $target"
Write-Host '끝났습니다.'
