#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$HOME/Applications/Askbox.app"
LEGACY="$HOME/Applications/claude-widget.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
running=no
restore_login=no

for app in "$DEST" "$LEGACY"; do
  [[ -d "$app" ]] || continue
  identifier=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")
  [[ "$identifier" == io.github.chiptune93.askbox ]] || { echo "다른 앱이 설치 경로를 사용합니다: $app" >&2; exit 1; }
done

if [[ -x "$LEGACY/Contents/MacOS/claude-widget" ]]; then
  status=$("$LEGACY/Contents/MacOS/claude-widget" --login-status)
  if [[ "$status" == *"로그인하면 저절로 뜹니다"* || "$status" == *"시스템 설정에서 허용해야 켜집니다"* ]]; then
    restore_login=yes
    "$LEGACY/Contents/MacOS/claude-widget" --login-off
  fi
fi

for executable in "$DEST/Contents/MacOS/Askbox" "$LEGACY/Contents/MacOS/claude-widget"; do
  if pgrep -f "^$executable$" >/dev/null; then
    running=yes
    pkill -f "^$executable$"
    # **끝날 때까지 기다린다.** 끝나는 중인 앱을 바로 다시 열면 LaunchServices 가
    # -600 으로 거절했다(실측 2026-09-30) — 설치는 됐는데 위젯이 사라진 채로 끝난다.
    for _ in {1..50}; do
      pgrep -f "^$executable$" >/dev/null || break
      sleep 0.1
    done
  fi
done

mkdir -p "$HOME/Applications"
ditto "$ROOT/build/Askbox.app" "$DEST"
if [[ "$restore_login" == yes ]]; then
  "$DEST/Contents/MacOS/Askbox" --login-on
fi
if [[ -d "$LEGACY" ]]; then
  "$LSREGISTER" -u "$LEGACY" >/dev/null 2>&1 || true
  rm -rf "$LEGACY"
fi
echo "설치됨: $DEST"

# 띄우기는 **다시 시도한다.** 앱이 막 끝난 직후에는 open 이 한동안 실패할 수 있다.
# 끝내 못 띄워도 설치는 끝났으므로 실패로 치지 않는다 — 대신 무엇을 하면 되는지 말한다.
launch() {
  for attempt in 1 2 3 4 5; do
    open "$1" 2>/dev/null && return 0
    [[ $attempt -lt 5 ]] && sleep 1
  done
  echo "⚠️  설치는 됐지만 앱을 띄우지 못했습니다. 직접 여세요: open \"$1\"" >&2
  return 0
}
if [[ "$running" == yes ]]; then launch "$DEST"; fi
