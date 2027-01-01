#!/bin/bash
# 태그 하나의 배포 파일을 맞춘다 — 윈도우 설치 파일과 맥 zip.
#
#   bash scripts/release-files.sh v0.1.7            # 만들고 받아서 release-files/v0.1.7/ 에 둔다
#   bash scripts/release-files.sh v0.1.7 --upload   # 맥 zip 을 Release 에 올리고 설명에 맥 안내를 붙인다
#
# 윈도우 설치 파일은 태그를 푸시하면 .github/workflows/release-windows.yml 이 만든다.
# 여기서는 그 실행이 끝나길 기다렸다가 받는다. 맥 zip 은 맥 러너에 Pillow 를 들이지
# 않으려고 이 기계에서 만든다 — **태그 시점 코드로.** 임시 worktree 에서 빌드하므로
# 작업 중인 코드가 섞이지 않는다.
#
# 서명: 맥 zip 은 ad-hoc 이다. 개인 인증서 이름에는 이메일이 들어 있고, 공증이 없으면
# 어느 쪽이든 Gatekeeper 가 막는다(루트 README 의 [서명이 없어서 생기는 일]).
#
# 종료코드: 0 성공 · 1 실패 · 2 전제 불충족(태그 없음·gh 로그인 없음 등, 아무것도 안 했다)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${1:-}"
UPLOAD=no
[[ "${2:-}" == "--upload" ]] && UPLOAD=yes

fail() { echo "❌ $1" >&2; exit 1; }
stop() { echo "⛔️ $1" >&2; exit 2; }

[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || stop "태그를 v0.1.7 처럼 주세요"
VERSION="${TAG#v}"
command -v gh >/dev/null || stop "gh 가 없습니다"
gh auth status >/dev/null 2>&1 || stop "gh 에 로그인돼 있지 않습니다 — ! gh auth login"
git -C "$ROOT" rev-parse -q --verify "refs/tags/$TAG" >/dev/null || stop "로컬에 태그가 없습니다: $TAG"
git -C "$ROOT" ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null || stop "원격에 태그가 없습니다 — 먼저 푸시하세요: $TAG"

# 태그의 앱 버전이 태그와 같아야 한다 — 다르면 이름표와 내용이 다른 파일이 나간다.
plist_version=$(git -C "$ROOT" show "$TAG:MACs/Resources/Info.plist" \
  | plutil -extract CFBundleShortVersionString raw -o - -)
[[ "$plist_version" == "$VERSION" ]] || stop "태그 $TAG 의 Info.plist 버전이 $plist_version 입니다"

OUT="$ROOT/release-files/$TAG"
mkdir -p "$OUT"
ZIP="claude-widget-$VERSION-macos-arm64.zip"
EXE="claude-widget-Setup-$VERSION.exe"

# ── 1. 맥 zip — 태그 시점 코드로 ─────────────────────────────────────────────
echo "🍎 맥 zip ($TAG)"
WORK="$(mktemp -d)"
cleanup() {
  git -C "$ROOT" worktree remove --force "$WORK/src" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT
git -C "$ROOT" worktree add --detach "$WORK/src" "$TAG" >/dev/null
mkdir -p "$WORK/src/MACs/build" && touch "$WORK/src/MACs/build/.metadata_never_index"
(cd "$WORK/src/MACs" && APP_SIGN_IDENTITY=- CONFIG=release ./scripts/bundle.sh >"$WORK/bundle.log" 2>&1) \
  || { tail -20 "$WORK/bundle.log" >&2; fail "맥 빌드에 실패했습니다"; }
APP="$WORK/src/MACs/build/claude-widget.app"
built=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
[[ "$built" == "$VERSION" ]] || fail "빌드한 앱 버전이 $built 입니다"
codesign --verify --deep --strict "$APP" || fail "서명 검증에 실패했습니다"
rm -f "$OUT/$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$ZIP"
(cd "$OUT" && shasum -a 256 "$ZIP" > "$ZIP.sha256")
echo "  ✓ $OUT/$ZIP"

# ── 2. 윈도우 설치 파일 — 워크플로가 끝나길 기다렸다가 받는다 ─────────────
echo "🪟 윈도우 설치 파일 ($TAG)"
run_id=""
for _ in $(seq 1 30); do
  run_id=$(gh run list --repo Chiptune93/claude-widget --workflow release-windows.yml -L 20 \
    --json databaseId,headBranch --jq "[.[] | select(.headBranch == \"$TAG\")][0].databaseId // empty")
  [[ -n "$run_id" ]] && break
  sleep 5
done
[[ -n "$run_id" ]] || fail "태그 $TAG 의 윈도우 워크플로 실행을 찾지 못했습니다"
gh run watch "$run_id" --repo Chiptune93/claude-widget --exit-status >/dev/null \
  || fail "윈도우 워크플로가 실패했습니다: gh run view $run_id --log-failed"
gh release download "$TAG" --repo Chiptune93/claude-widget --dir "$OUT" --clobber \
  --pattern "$EXE" --pattern "$EXE.sha256"

# ── 3. 체크섬 — 받은 파일이 올라간 것과 같은가 ──────────────────────────────
# 윈도우가 쓴 .sha256 은 줄 끝이 CRLF 라 shasum -c 가 이름을 못 읽는다 — 값만 비교한다.
check() {
  local file="$1" want got
  want=$(tr -d '\r' < "$OUT/$file.sha256" | cut -d' ' -f1)
  got=$(shasum -a 256 "$OUT/$file" | cut -d' ' -f1)
  [[ "$want" == "$got" ]] || fail "체크섬이 다릅니다: $file"
  echo "  ✓ $file  ${got:0:12}…"
}
check "$EXE"
check "$ZIP"

# ── 4. Release 에 맥 zip 과 안내 ─────────────────────────────────────────────
if [[ "$UPLOAD" == yes ]]; then
  echo "⬆️  Release $TAG 에 맥 zip 을 올립니다"
  gh release upload "$TAG" --repo Chiptune93/claude-widget --clobber "$OUT/$ZIP" "$OUT/$ZIP.sha256"
  body=$(gh release view "$TAG" --repo Chiptune93/claude-widget --json body --jq .body | tr -d '\r')
  if [[ "$body" != *"## macOS"* ]]; then
    mac=$(sed "s/{version}/$VERSION/g" "$ROOT/.github/release-notes-macos.md")
    [[ "$body" == "## Windows"* ]] || body="## Windows — \`$EXE\`"$'\n\n'"$body"
    printf '%s\n\n%s\n' "$body" "$mac" > "$WORK/notes.md"
    gh release edit "$TAG" --repo Chiptune93/claude-widget --notes-file "$WORK/notes.md" >/dev/null
    echo "  ✓ 설명에 맥 안내를 붙였습니다"
  fi
fi

echo "✅ $OUT"
ls -1 "$OUT"
