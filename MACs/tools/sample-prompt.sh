#!/bin/bash
# 승인 프롬프트의 실제 렌더링을 뜨기 위한 일회용 리그.
# 격리된 tmux 세션에 claude 를 띄우고, 승인이 필요한 일을 시킨 뒤 화면을 뜬다.
# 아무것도 실행되지 않는다 — default 권한 모드라 프롬프트에서 멈춘다.
set -uo pipefail
SESSION="ask-sample"
DIR="${1:-$PWD}"
OUT="${2:-/tmp/askbox-sample}"
mkdir -p "$OUT"

tmux kill-session -t "$SESSION" 2>/dev/null
tmux new-session -d -s "$SESSION" -x 120 -y 40 -c "$DIR" \
  "claude --permission-mode default" || { echo "세션 생성 실패"; exit 1; }

sleep 6
tmux capture-pane -p -t "$SESSION" > "$OUT/00-startup.txt"

tmux send-keys -t "$SESSION" '/tmp/askbox-sample-target.txt 파일을 bash touch 명령으로 만들어줘' 
sleep 1
tmux send-keys -t "$SESSION" Enter

for i in $(seq 1 30); do
  sleep 2
  tmux capture-pane -p -t "$SESSION" > "$OUT/01-live.txt"
  if grep -qE 'Do you want|❯ *1\.|1\. Yes' "$OUT/01-live.txt"; then
    cp "$OUT/01-live.txt" "$OUT/02-prompt.txt"
    echo "프롬프트 포착 (${i}회차)"
    exit 0
  fi
done
echo "프롬프트 미포착 — 마지막 화면은 $OUT/01-live.txt"
exit 1
