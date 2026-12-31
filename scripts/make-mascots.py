#!/usr/bin/env python3
"""기본 마스코트 GIF 네 장을 그린다 — 질문 쪽지가 나오는 상자.

그림의 원본은 이 파일이다. 맥·윈도우 두 판에 같은 파일을 쓴다. Pillow 가 필요하다.

    python3 scripts/make-mascots.py
"""

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
TARGETS = [ROOT / "MACs/Sources/Askbox/Mascots", ROOT / "WIN/app/assets/mascots"]

GRID = 24
SCALE = 20  # 24칸 × 20 = 480px

# 0번은 투명. 앰버는 「기다리는 중」 신호라 상자에는 쓰지 않고 물음표에만 쓴다.
CLEAR, BODY, SHADE, LID, EYE, PAPER, LINE, MARK = range(8)
PALETTE = [
    (0, 0, 0), (84, 168, 160), (58, 126, 122), (126, 204, 192),
    (24, 32, 36), (240, 238, 228), (170, 170, 162), (232, 163, 61),
]


class Canvas:
    def __init__(self):
        self.px = [[CLEAR] * GRID for _ in range(GRID)]

    def rect(self, x, y, w, h, color):
        for row in range(max(y, 0), min(y + h, GRID)):
            for col in range(max(x, 0), min(x + w, GRID)):
                self.px[row][col] = color

    def image(self):
        im = Image.new("P", (GRID, GRID), CLEAR)
        im.putpalette([v for c in PALETTE for v in c])
        im.putdata([v for row in self.px for v in row])
        return im.resize((GRID * SCALE, GRID * SCALE), Image.NEAREST)


def paper(c, x, y, mark=True):
    """쪽지 한 장. 물음표가 있거나 글줄만 있다."""
    c.rect(x, y, 8, 12 - y, PAPER)  # 뚜껑 아래로는 나오지 않는다
    if mark:
        for dx, dy, w in [(2, 1, 4), (5, 2, 1), (4, 3, 2), (3, 4, 2), (3, 6, 2)]:
            c.rect(x + dx, y + dy, w, 1, MARK)
    else:
        c.rect(x + 2, y + 2, 4, 1, LINE)
        c.rect(x + 2, y + 4, 3, 1, LINE)


def box(c, look=0, blink=False, lid=0, squash=0):
    """몸통과 뚜껑. lid 는 뚜껑이 들린 칸 수, look 은 눈이 향하는 쪽."""
    top = 13 + squash
    c.rect(4, top, 16, 22 - top, BODY)
    c.rect(4, 20, 16, 2, SHADE)
    c.rect(3, top - 2 - lid, 18, 2, LID)
    if lid:
        c.rect(5, top - lid, 14, lid, EYE)
    eye_y = top + 2
    for x in (7, 14):
        if blink:
            c.rect(x + look, eye_y + 1, 3, 1, EYE)
        else:
            c.rect(x + look, eye_y, 2, 3, EYE)
    c.rect(10 + look, eye_y + 4, 3, 1, EYE)


def frame(draw):
    c = Canvas()
    draw(c)
    return c.image()


def open_box(c, papers, **kw):
    """쪽지가 상자 뒤에서 솟는다 — 쪽지를 먼저 그리고 몸통이 덮는다."""
    for x, y, mark in papers:
        paper(c, x, y, mark)
    box(c, **kw)


def idle():
    looks = [dict(), dict(), dict(blink=True), dict(), dict(look=-1), dict(look=-1),
             dict(), dict(blink=True), dict(), dict(look=1), dict(look=1), dict()]
    return [(frame(lambda c, k=k: box(c, **k)), 120 if k.get("blink") else 300) for k in looks]


def asking():
    return [(frame(lambda c, y=y: open_box(c, [(8, y, True)])), ms)
            for y, ms in [(3, 160), (2, 160), (1, 420), (2, 160), (3, 160), (4, 240)]]


def queued():
    steps = [(4, 2, 5), (3, 2, 4), (4, 1, 4), (5, 2, 3)]
    return [(frame(lambda c, s=s: open_box(
        c, [(3, s[0], False), (13, s[2], False), (8, s[1], True)])), 200) for s in steps]


def working():
    steps = [dict(), dict(lid=1), dict(lid=2), dict(squash=1)]
    return [(frame(lambda c, k=k: box(c, **k)), 160) for k in steps]


def save(name, frames):
    images = [im for im, _ in frames]
    for target in TARGETS:
        images[0].save(
            target / f"{name}.gif", save_all=True, append_images=images[1:],
            duration=[ms for _, ms in frames], loop=0, disposal=2,
            transparency=CLEAR, background=CLEAR, optimize=False)


if __name__ == "__main__":
    for make in (idle, asking, queued, working):
        save(make.__name__, make())
        print(f"✅ {make.__name__}.gif")
