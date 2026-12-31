#!/bin/bash
# AppIcon.icns 생성. 생성 산출물이라 커밋하지 않는다.
#
# 도크에 안 뜨는 앱(LSUIElement)이라도 아이콘은 필요하다 — 시스템 설정의
# 「로그인 항목」 목록에 이 그림이 뜨고, 거기가 사용자가 이 앱을 끄러 가는 자리다.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$WORK"

python3 - "$WORK" "$ROOT/Sources/Askbox/Mascots/idle.gif" <<'PY'
import sys
from PIL import Image, ImageDraw

work, mascot = sys.argv[1], sys.argv[2]
S = 1024
im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(im)
# 페인의 검정. 앱 색 세계가 터미널 안이라는 것을 아이콘에서부터 말한다.
d.rounded_rectangle([0, 0, S, S], radius=int(S * 0.22), fill=(26, 26, 28, 255))
d.rounded_rectangle([0, 0, S, S], radius=int(S * 0.22), outline=(255, 255, 255, 28), width=6)
# 앱에 든 기본 마스코트(idle 첫 프레임)를 가운데 얹는다. GIF 캔버스는 아래로 치우쳐
# 있어 보이는 칸만 잘라 쓰고, 픽셀 아트라 계단 보간으로 키운다.
# 윈도우 make-icon.mjs 와 같은 비율(가로 0.70)이다.
gif = Image.open(mascot)
gif.seek(0)
frame = gif.convert("RGBA")
frame = frame.crop(frame.getchannel("A").getbbox())
w = round(S * 0.70)
h = round(frame.height * w / frame.width)
frame = frame.resize((w, h), Image.NEAREST)
im.alpha_composite(frame, ((S - w) // 2, (S - h) // 2))

for size in (16, 32, 64, 128, 256, 512):
    im.resize((size, size), Image.LANCZOS).save(f"{work}/icon_{size}x{size}.png")
    im.resize((size*2, size*2), Image.LANCZOS).save(f"{work}/icon_{size}x{size}@2x.png")
im.save(f"{work}/icon_512x512@2x.png")
print("아이콘 프레임 생성 완료")
PY

iconutil -c icns "$WORK" -o "$ROOT/Resources/AppIcon.icns"
echo "✅ Resources/AppIcon.icns"
