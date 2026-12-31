#!/bin/bash
# Claude Code 의 Notification 훅 — 입력 대기 사실을 spool 파일 한 건으로 떨군다.
#
# 훅은 claude 와 같은 페인 안에서 돌기 때문에 $TMUX_PANE 을 그대로 물려받는다.
# 그래서 cwd 로 페인을 되짚을 필요가 없다 — 어느 페인이 묻고 있는지가 확정이다.
#
# 화면은 저장하지 않는다. 앱은 이 신호로 해당 페인을 캡처하고,
# 앱이 꺼져 있던 동안의 기록은 다시 실행할 때 안내한다.
set -uo pipefail
umask 077

SPOOL="${ASKBOX_SPOOL:-$HOME/Library/Application Support/Askbox/pending}"
mkdir -p "$SPOOL" || exit 0
chmod 700 "$SPOOL" 2>/dev/null || exit 0

payload=$(cat)

pane="${TMUX_PANE:-}"
session=""
if [ -n "$pane" ] && command -v tmux >/dev/null 2>&1; then
  session=$(tmux display -p -t "$pane" '#{session_name}' 2>/dev/null || true)
fi

# 파일명은 페인 단위. 같은 페인이 다시 물으면 옛 요청을 덮는다 —
# 답하지 않은 요청이 두 건 쌓이는 상태는 존재하지 않는다.
key="${pane:-nopane}"
key="${key//%/pane}"
out="$SPOOL/$key.json"
tmp=$(mktemp "$SPOOL/.askbox.XXXXXXXX") || exit 0

python3 - "$tmp" "$pane" "$session" <<'PY' "$payload"
import json, sys, time
tmp, pane, session = sys.argv[1], sys.argv[2], sys.argv[3]
raw = sys.argv[4]
try:
    hook = json.loads(raw)
except Exception:
    hook = {}
if not isinstance(hook, dict):
    hook = {}
hook = {key: hook[key] for key in ("cwd", "message", "notification_type") if isinstance(hook.get(key), str)}
record = {
    "schema": 1,
    "ts": time.time(),
    "pane": pane,
    "tmuxSession": session,
    "hook": hook,
}
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(record, f, ensure_ascii=False, indent=2)
PY
[ "$?" -eq 0 ] || { rm -f "$tmp"; exit 0; }

# 원자적 등장 — 위젯이 반쯤 쓰인 파일을 읽는 일이 없게.
mv -f "$tmp" "$out" 2>/dev/null || rm -f "$tmp"
exit 0
