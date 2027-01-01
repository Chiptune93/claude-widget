#!/bin/bash
# claude-widget.app 번들 조립. swift build 산출물을 .app 구조로 감싸고 서명한다.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${CONFIG:-release}"
APP_NAME="claude-widget"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"

echo "📦 빌드 중 ($CONFIG)..."
swift build --package-path "$ROOT" -c "$CONFIG"

BIN="$(swift build --package-path "$ROOT" -c "$CONFIG" --show-bin-path)/$APP_NAME"
if [[ ! -x "$BIN" ]]; then
  echo "❌ 실행 파일이 없습니다: $BIN" >&2
  exit 1
fi

echo "🧹 번들 조립..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
BUILD_TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
/usr/libexec/PlistBuddy -c "Add :AskboxBuildTimestamp string $BUILD_TIMESTAMP" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 그림의 재료(스크립트 · idle 마스코트)가 바뀌었으면 다시 만든다 — 있는지만 보면
# 이미 깐 기계가 `make update` 뒤에도 옛 아이콘을 계속 싣는다.
ICNS="$ROOT/Resources/AppIcon.icns"
if [[ ! -f "$ICNS" || "$ROOT/scripts/make-icon.sh" -nt "$ICNS" \
      || "$ROOT/Sources/Askbox/Mascots/idle.gif" -nt "$ICNS" ]]; then
  "$ROOT/scripts/make-icon.sh"
fi
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# 함께 싣고 다니는 기본 마스코트. SwiftPM 이 만든 리소스 번들을 앱 안으로 옮긴다 —
# 없으면 설치본에서만 얼굴이 사라진다(개발 빌드는 `Bundle.module` 로 찾으므로 멀쩡하다).
RESOURCE_BUNDLE="$(dirname "$BIN")/Askbox_Askbox.bundle"
if [[ -d "$RESOURCE_BUNDLE" ]]; then
  cp -R "$RESOURCE_BUNDLE" "$APP/Contents/Resources/"
  # 앱 번들에서 바로 찾을 수 있는 자리에도 둔다 (Bundle.main 경로).
  mkdir -p "$APP/Contents/Resources/Mascots"
  cp "$RESOURCE_BUNDLE"/Contents/Resources/Mascots/*.gif "$APP/Contents/Resources/Mascots/" 2>/dev/null || true
else
  echo "⚠️  기본 마스코트 번들을 찾지 못했습니다 — 기본 그림 없이 빌드합니다" >&2
fi

# 로그인 항목용 LaunchAgent. `SMAppService.agent` 는 **번들 안의 이 자리**만 본다.
mkdir -p "$APP/Contents/Library/LaunchAgents"
cp "$ROOT/Resources/LaunchAgents/"*.plist "$APP/Contents/Library/LaunchAgents/"

# 서명 identity 우선순위: 환경변수 > Apple Development > ad-hoc
#
# **ad-hoc 으로 서명하면 빌드마다 identity 가 달라져 권한 허용이 매번 끊긴다.**
# 이 앱은 Apple Events(Terminal.app · iTerm2 어댑터)와 손쉬운 사용(키 주입) 권한을
# 쓰므로, 그때마다 사용자가 시스템 설정을 다시 열어야 한다. Team ID 가 있는 인증서로
# 서명하면 지정 요구사항이 `teamid:` 로 잡혀 재빌드해도 유지된다.
#
# 변수 이름은 같은 사람이 만든 다른 앱과 같은 `APP_SIGN_IDENTITY` 다 —
# 한 기계에서 앱을 옮겨 다닐 때마다 무엇을 export 해야 하는지 다시 찾지 않도록.
IDENTITY="${APP_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  APPLE_DEV="$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)"
  IDENTITY="${APPLE_DEV:--}"
fi
echo "🔏 서명: $IDENTITY"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP"

echo "✅ $APP"
if [[ "$IDENTITY" == "-" ]]; then
  echo "   ⚠️  ad-hoc 서명입니다 — 재빌드할 때마다 터미널 접근 권한을 다시 물어봅니다."
  echo "      Xcode → Settings → Accounts 에서 'Apple Development' 인증서를 만들면 사라집니다."
else
  TEAM="$(codesign -dvvv "$APP" 2>&1 | awk -F= '/^TeamIdentifier=/ { print $2 }')"
  [[ -n "$TEAM" && "$TEAM" != "not set" ]] \
    && echo "   TeamIdentifier $TEAM — 재빌드해도 권한 허용이 유지됩니다."
fi
