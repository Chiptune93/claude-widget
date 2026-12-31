#!/bin/bash
# Claude Code 의 Notification 훅 (윈도우 판) — 입력 대기 사실을 spool 파일 한 건으로 떨군다.
#
# **이 스크립트는 WSL 안에서 돈다.** claude 가 거기 있기 때문이다. 그런데 읽는 쪽인
# 위젯은 윈도우에 있다. 그 사이를 어떻게 건널지가 윈도우 판의 유일한 설계 문제였고,
# 답은 **윈도우 쪽에 쓰는 것**이다 — `ASKBOX_SPOOL` 이 `/mnt/c/...` 를 가리킨다.
#
# 반대 길(리눅스 쪽에 쓰고 위젯이 `\\wsl$\...` 로 읽기)도 되기는 한다(실측). 하지만
# 위젯이 **배포판 이름에 더해 리눅스 사용자의 홈까지** 알아야 하고(root 인지 일반
# 사용자인지에 따라 달라진다), 읽을 때마다 WSL 을 깨운다. 이쪽은 위젯이 **자기 폴더**만
# 읽으면 된다.
#
# 훅은 claude 와 같은 페인 안에서 돌기 때문에 $TMUX_PANE 을 그대로 물려받는다.
# 그래서 cwd 로 페인을 되짚을 필요가 없다 — 어느 페인이 묻고 있는지가 확정이다.
#
# 화면은 저장하지 않는다. 앱은 이 신호로 해당 페인을 캡처하고,
# 앱이 꺼져 있던 동안의 기록은 다시 실행할 때 안내한다.
# WSL에 Python이나 jq를 요구하지 않도록 Claude의 JSON을 그대로 싣는다.
set -uo pipefail
umask 077

# 설치할 때 위젯이 자기 자리를 적어 넣는다. 없으면 흔한 자리를 넘겨짚는다.
SPOOL="${ASKBOX_SPOOL:-}"
if [ -z "$SPOOL" ]; then
  win_home=$(wslpath -u "$(cmd.exe /c 'echo %APPDATA%' 2>/dev/null | tr -d '\r')" 2>/dev/null || true)
  [ -n "$win_home" ] && SPOOL="$win_home/Askbox/pending"
fi
[ -n "$SPOOL" ] || exit 0
mkdir -p "$SPOOL" 2>/dev/null || exit 0
chmod 700 "$SPOOL" 2>/dev/null || exit 0

payload=$(cat)
# 빈 입력이면 남길 것이 없다. 빈 파일을 만들면 읽는 쪽이 「깨진 기록」 으로 센다.
[ -n "$payload" ] || exit 0

pane="${TMUX_PANE:-}"
session=""
if [ -n "$pane" ] && command -v tmux >/dev/null 2>&1; then
  session=$(tmux display -p -t "$pane" '#{session_name}' 2>/dev/null || true)
fi

# JSON 문자열 안에 그대로 넣을 수 있게. 세션 이름에 따옴표가 들어갈 수 있다.
json_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' | tr -d '\n\r'
}

# 초 단위 실수. `date +%s.%N` 이 없는 환경이면 초 단위로 떨어진다 — 그래도 읽힌다.
now=$(date +%s.%N 2>/dev/null || date +%s)
case "$now" in *N) now=$(date +%s);; esac

# 파일명은 페인 단위. 같은 페인이 다시 물으면 옛 요청을 덮는다 —
# 답하지 않은 요청이 두 건 쌓이는 상태는 존재하지 않는다.
key="${pane:-nopane}"
key="${key//%/pane}"
# 배포판마다 같은 페인 번호를 쓸 수 있으므로 기록 이름도 분리한다.
if [ -n "${WSL_DISTRO_NAME:-}" ]; then
  distro_key=$(printf '%s' "$WSL_DISTRO_NAME" | od -An -tx1 | tr -d ' \n')
  key="$distro_key-$key"
fi
out="$SPOOL/$key.json"
tmp=$(mktemp "$SPOOL/.askbox.XXXXXXXX") || exit 0

{
  printf '{"schema":1,"ts":%s,"pane":"%s","tmuxSession":"%s","distro":"%s","hook":' \
    "$now" "$(json_escape "$pane")" "$(json_escape "$session")" "$(json_escape "${WSL_DISTRO_NAME:-}")"
  # **claude 가 준 것 그대로.** 손대지 않으므로 파싱 도구가 필요 없다.
  printf '%s' "$payload"
  printf '}\n'
} > "$tmp" 2>/dev/null || { rm -f "$tmp"; exit 0; }

# 원자적 등장 — 위젯이 반쯤 쓰인 파일을 읽는 일이 없게.
# `/mnt/c`(DrvFs) 에서도 rename 이 된다(2026-09-23 실측).
mv -f "$tmp" "$out" 2>/dev/null || rm -f "$tmp"
exit 0
