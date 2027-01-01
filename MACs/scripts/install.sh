#!/bin/bash
# claude-widget 설치 한 바퀴 — 사전점검 → 빌드·설치 → Notification 훅 등록 → 실행.
#
# `make install` 은 앱만 깐다. 다른 저장소에서도 알림 신호를 받으려면
# Notification 훅 등록이 필요하다. 훅이 없으면 15초 보조 스캔으로 확인한다.
#
# 종료코드: 0 성공 · 1 실패 · 2 사전점검 차단(설치를 시작하지 않았다)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="$ROOT/hook/askbox-hook.sh"
SETTINGS="$HOME/.claude/settings.json"
APP="$HOME/Applications/claude-widget.app"

WITH_HOOK=yes
LAUNCH=yes
ASSUME_YES=no

for arg in "$@"; do
  case "$arg" in
    --no-hook) WITH_HOOK=no ;;
    --no-launch) LAUNCH=no ;;
    -y|--yes) ASSUME_YES=yes ;;
    -h|--help)
      echo "사용법: install.sh [--no-hook] [--no-launch] [-y|--yes]"
      exit 0 ;;
    *) echo "❌ 모르는 옵션: $arg" >&2; exit 1 ;;
  esac
done

# ── 1. 사전점검 — 막힐 것은 빌드 10분 뒤가 아니라 지금 말한다 ────────────────
echo "🔍 사전점검"
blocked=""   # bash 3.2(맥 기본)에서 set -u 와 빈 배열이 충돌해 문자열로 모은다

os_major="$(sw_vers -productVersion | cut -d. -f1)"
if [ "$os_major" -lt 14 ]; then
  blocked+="   - macOS 14 이상이 필요합니다 (지금 $(sw_vers -productVersion))\n"
else
  echo "  ✓ macOS $(sw_vers -productVersion)"
fi

# Xcode 가 핵심 관문이다. 명령행 도구(CLT)만으로는 SwiftUI 매크로 플러그인이 없어
# 빌드가 «SwiftUIMacros not found» 로 죽는다 — 실측. 그래서 경로를 직접 본다.
dev_dir="$(xcode-select -p 2>/dev/null || true)"
case "$dev_dir" in
  *Xcode.app*)
    echo "  ✓ Xcode ($dev_dir)"
    ;;
  "")
    blocked+="   - Xcode 가 없습니다. App Store 에서 Xcode 16 이상을 설치한 뒤 다시 실행하세요\n"
    ;;
  *)
    blocked+="   - 명령행 도구(CLT)만 잡혀 있습니다 ($dev_dir) — SwiftUI 매크로가 없어 빌드가 실패합니다.\n"
    blocked+="     Xcode 16+ 설치 후: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer\n"
    ;;
esac

if command -v tmux >/dev/null 2>&1; then
  echo "  ✓ tmux $(tmux -V | awk '{print $2}')"
else
  blocked+="   - tmux 가 없습니다 — 위젯이 읽는 대상입니다 (brew install tmux)\n"
fi

if command -v python3 >/dev/null 2>&1; then
  echo "  ✓ python3 (훅 설정 병합에 씁니다)"
elif [ "$WITH_HOOK" = yes ]; then
  blocked+="   - python3 가 없어 ~/.claude/settings.json 을 병합할 수 없습니다 (--no-hook 으로 건너뜁니다)\n"
fi

# 없어도 설치는 된다 — 쓸 때 필요할 뿐이라 경고로 남긴다.
command -v claude >/dev/null 2>&1 \
  && echo "  ✓ claude" \
  || echo "  ⚠️  claude 명령이 없습니다 — 앱은 깔리지만 받을 물음이 없습니다"

if [ -n "$blocked" ]; then
  echo
  echo "⛔️ 설치를 시작하지 않았습니다. 아래를 먼저 해결하세요:" >&2
  printf '%b' "$blocked" >&2
  exit 2
fi

# ── 2. 빌드 · 설치 ──────────────────────────────────────────────────────────
echo
echo "🔨 빌드·설치 (처음이면 몇 분 걸립니다)"
# make 는 레시피가 실패하면 2 로 끝난다 — 그대로 두면 「사전점검 차단」 과 구별되지 않는다.
make -C "$ROOT" install || { echo "❌ 빌드·설치에 실패했습니다" >&2; exit 1; }

# ── 3. Notification 훅 — 다른 저장소에서도 입력 대기 신호를 받는다 ──────────
if [ "$WITH_HOOK" = yes ]; then
  echo
  echo "🪝 Notification 알림 훅을 ~/.claude/settings.json 에 등록합니다"
  echo "   추가할 명령: $HOOK"
  echo "   ⚠️  전역 훅이라 모든 저장소의 입력 대기가 이 위젯으로 모입니다"
  # 설정 관리 도구가 이 파일을 통째로 덮어쓰는 기계가 있다. 거기서는 여기 쓴 것이
  # 다음 배포에 사라지므로, 그쪽 원본에 넣어야 한다 — 조용히 사라지면 원인을 못 찾는다.
  echo "   ℹ️  설정 관리 도구로 이 파일을 배포한다면 그 도구의 원본 설정에도 넣으세요 (다음 배포 때 덮어써집니다)"
  if [ "$ASSUME_YES" != yes ]; then
    if [ -t 0 ]; then
      printf "   진행할까요? [y/N] "
      read -r answer
      [ "$answer" = y ] || [ "$answer" = Y ] || { echo "   건너뜁니다"; WITH_HOOK=skip; }
    else
      echo "   ⏭  확인을 받을 수 없어 건너뜁니다 (-y 를 주면 그대로 등록합니다)"
      WITH_HOOK=skip
    fi
  fi
fi

if [ "$WITH_HOOK" = yes ]; then
  mkdir -p "$(dirname "$SETTINGS")"
  [ -f "$SETTINGS" ] || { umask 077; echo '{}' > "$SETTINGS"; }
  backup="$SETTINGS.askbox-backup-$(date +%Y%m%d%H%M%S)"
  cp "$SETTINGS" "$backup"
  chmod 600 "$backup"
  HOOK="$HOOK" SETTINGS="$SETTINGS" python3 - <<'PY'
import json, os, sys, tempfile

path = os.environ["SETTINGS"]
hook = os.environ["HOOK"]
with open(path, encoding="utf-8") as f:
    text = f.read().strip() or "{}"
try:
    data = json.loads(text)
except json.JSONDecodeError as e:
    sys.exit("   ❌ settings.json 을 읽지 못했습니다(%s). 백업은 그대로 두고 멈춥니다." % e)
if not isinstance(data, dict):
    sys.exit("   ❌ settings.json 최상위 값이 객체가 아닙니다. 백업을 두고 멈춥니다.")
hooks = data.setdefault("hooks", {})
if not isinstance(hooks, dict):
    sys.exit("   ❌ hooks 설정 형식이 객체가 아닙니다. 백업을 두고 멈춥니다.")

def merge(event, matcher, marker, command, timeout=None):
    entries = hooks.setdefault(event, [])
    if not isinstance(entries, list):
        sys.exit("   ❌ %s 설정 형식이 배열이 아닙니다. 백업을 두고 멈춥니다." % event)
    replacement = {"type": "command", "command": command}
    if timeout is not None:
        replacement["timeout"] = timeout
    updated = []
    for entry in entries:
        if not isinstance(entry, dict) or not isinstance(entry.get("hooks"), list):
            updated.append(entry)
            continue
        retained = [item for item in entry["hooks"] if not (isinstance(item, dict) and marker in (item.get("command") or ""))]
        if retained:
            updated.append({**entry, "hooks": retained})
    updated.append({"matcher": matcher, "hooks": [replacement]})
    hooks[event] = updated

merge("Notification", "*", "askbox-hook.sh", '"%s"' % hook)
# 이전 설치의 Askbox 대기 훅만 제거한다. 다른 제공자의 훅은 보존한다.
for event in ("PermissionRequest", "PreToolUse"):
    if event not in hooks:
        continue
    if not isinstance(hooks[event], list):
        sys.exit("   ❌ %s 설정 형식이 배열이 아닙니다. 백업을 두고 멈춥니다." % event)
    entries = []
    for entry in hooks[event]:
        if not isinstance(entry, dict) or not isinstance(entry.get("hooks"), list):
            entries.append(entry)
            continue
        retained = [item for item in entry["hooks"] if not (
            isinstance(item, dict) and isinstance(item.get("command"), str)
            and "askbox-bridge.sh" in item["command"])]
        if retained:
            entries.append({**entry, "hooks": retained})
    if entries:
        hooks[event] = entries
    else:
        del hooks[event]
fd, temporary = tempfile.mkstemp(prefix=".askbox-settings-", dir=os.path.dirname(path))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(temporary, path)
finally:
    if os.path.exists(temporary):
        os.unlink(temporary)
print("   ✓ 등록했습니다")
PY
  echo "   백업: $backup"
  echo "   되돌리려면: cp \"$backup\" \"$SETTINGS\""
  echo "   ↻ 이미 떠 있는 claude 세션은 재시작해야 훅이 걸립니다"
fi

# ── 4. 실행 ────────────────────────────────────────────────────────────────
if [ "$LAUNCH" = yes ]; then
  echo
  # 설치 단계가 방금 앱을 끝냈을 수 있다 — open 이 한동안 실패하므로 다시 시도한다.
  launched=no
  for attempt in 1 2 3 4 5; do
    if open "$APP" 2>/dev/null; then launched=yes; break; fi
    [ "$attempt" -lt 5 ] && sleep 1
  done
  if [ "$launched" = no ]; then
    echo "⚠️  설치는 됐지만 앱을 띄우지 못했습니다. 직접 여세요: open \"$APP\"" >&2
    exit 0
  fi
  echo "🚀 띄웠습니다: $APP"
  echo "   마스코트 우클릭 → 설정에서 «로그인 시 자동 실행» 을 켤 수 있습니다"
fi
