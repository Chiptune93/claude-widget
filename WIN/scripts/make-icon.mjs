/**
 * `build/` 의 아이콘들을 만든다. **생성 산출물이라 커밋하지 않는다** — 맥 판
 * `MACs/scripts/make-icon.sh` 와 같은 자리, 같은 그림이다.
 *
 * 그림은 맥과 똑같다: 페인의 검정 바탕, 거의 안 보이는 테두리, 그 가운데 **앱에 든
 * 기본 마스코트(`idle` 첫 프레임)**. 위젯에서 보던 얼굴이 바로가기에도 뜬다.
 *
 * 트레이 아이콘은 **여기서 안 만든다** — 앱에 든 마스코트(GIF)를 쓰는데, Electron 의
 * `nativeImage` 가 GIF 를 못 읽어서(실측 2026-09-23) 화면 쪽에서 캔버스로 PNG 로 바꿔
 * 넘긴다(`app/renderer/renderer.js` 의 `sendTrayIcons`).
 *
 * **의존성 없이 GIF 를 읽고 PNG 를 직접 쓴다.** 맥 쪽은 Pillow 를 쓰지만 윈도우
 * 기계에 python 이 없고(실측), 아이콘 하나 만들자고 공급망을 늘리지 않는다.
 * zlib 은 노드 내장이고 PNG 는 그 위에 CRC 만 얹으면 된다. GIF 는 첫 프레임만
 * 필요해서 LZW 풀기 하나로 끝난다.
 */

import { deflateSync } from 'node:zlib';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// ── 색 (맥 판 Design.swift 와 같은 값) ───────────────────────────────────────
const BASE = [26, 26, 28, 255];
const BORDER = [255, 255, 255, 28];

// ── 모양 ─────────────────────────────────────────────────────────────────────

/** 둥근 네모까지의 거리. 음수면 안이다. */
function roundedRect(x, y, x0, y0, x1, y1, r) {
  const dx = Math.max(x0 + r - x, 0, x - (x1 - r));
  const dy = Math.max(y0 + r - y, 0, y - (y1 - r));
  return Math.hypot(dx, dy) - r;
}

/** 위에 얹는다. 색은 0~255, 알파도 0~255. */
function over(dst, src) {
  const sa = src[3] / 255;
  const da = dst[3] / 255;
  const a = sa + da * (1 - sa);
  if (a === 0) return [0, 0, 0, 0];
  const mix = (i) => (src[i] * sa + dst[i] * da * (1 - sa)) / a;
  return [mix(0), mix(1), mix(2), a * 255];
}

// ── GIF 첫 프레임 ────────────────────────────────────────────────────────────

/** GIF 의 LZW 를 푼다. 색 번호 `count` 개를 돌려준다. */
function unLzw(data, minCode, count) {
  const clear = 1 << minCode;
  const eoi = clear + 1;
  const prefix = new Int16Array(4096);
  const suffix = new Uint8Array(4096);
  const stack = new Uint8Array(4097);
  for (let c = 0; c < clear; c += 1) suffix[c] = c;

  const out = new Uint8Array(count);
  let o = 0;
  let size = minCode + 1;
  let next = eoi + 1;
  let prev = -1;
  let head = 0;           // 직전 줄의 첫 글자
  let acc = 0;
  let bits = 0;
  let i = 0;
  while (o < count) {
    while (bits < size) {
      if (i >= data.length) return out;
      acc |= data[i++] << bits;
      bits += 8;
    }
    const code = acc & ((1 << size) - 1);
    acc >>>= size;
    bits -= size;
    if (code === clear) { size = minCode + 1; next = eoi + 1; prev = -1; continue; }
    if (code === eoi) break;
    if (prev === -1) { out[o++] = code; prev = code; head = code; continue; }

    let sp = 0;
    let c = code;
    // 아직 사전에 없는 번호 — 직전 줄 + 그 첫 글자다.
    if (code >= next) { stack[sp++] = head; c = prev; }
    while (c >= clear) { stack[sp++] = suffix[c]; c = prefix[c]; }
    stack[sp++] = c;
    head = c;
    while (sp > 0 && o < count) out[o++] = stack[--sp];
    if (next < 4096) {
      prefix[next] = prev;
      suffix[next] = head;
      next += 1;
      if (next === 1 << size && size < 12) size += 1;
    }
    prev = code;
  }
  return out;
}

/** GIF 의 첫 프레임을 RGBA 로. 투명 칸은 알파 0. */
function gifFirstFrame(buf) {
  if (buf.toString('latin1', 0, 3) !== 'GIF') throw new Error('GIF 가 아니다');
  const W = buf.readUInt16LE(6);
  const H = buf.readUInt16LE(8);
  let p = 13;
  let table = null;
  if (buf[10] & 0x80) {
    const n = 2 << (buf[10] & 7);
    table = buf.subarray(p, p + 3 * n);
    p += 3 * n;
  }
  let transparent = -1;
  const skipBlocks = () => { while (buf[p] !== 0) p += buf[p] + 1; p += 1; };

  while (p < buf.length) {
    const kind = buf[p++];
    if (kind === 0x21) {
      // 확장 — 그래픽 제어(0xF9)에서 투명 색 번호만 챙긴다.
      const label = buf[p++];
      if (label === 0xf9 && buf[p + 1] & 1) transparent = buf[p + 4];
      skipBlocks();
    } else if (kind === 0x2c) {
      const x0 = buf.readUInt16LE(p);
      const y0 = buf.readUInt16LE(p + 2);
      const w = buf.readUInt16LE(p + 4);
      const h = buf.readUInt16LE(p + 6);
      const flags = buf[p + 8];
      p += 9;
      if (flags & 0x80) {
        const n = 2 << (flags & 7);
        table = buf.subarray(p, p + 3 * n);
        p += 3 * n;
      }
      const minCode = buf[p++];
      const parts = [];
      while (buf[p] !== 0) { parts.push(buf.subarray(p + 1, p + 1 + buf[p])); p += buf[p] + 1; }
      const index = unLzw(Buffer.concat(parts), minCode, w * h);

      // 비월 저장이면 줄 순서가 0,8,… / 4,12,… / 2,6,… / 1,3,… 이다.
      const rows = [];
      if (flags & 0x40) {
        for (const [start, step] of [[0, 8], [4, 8], [2, 4], [1, 2]]) {
          for (let r = start; r < h; r += step) rows.push(r);
        }
      } else {
        for (let r = 0; r < h; r += 1) rows.push(r);
      }

      const pixels = Buffer.alloc(W * H * 4);
      rows.forEach((row, k) => {
        for (let col = 0; col < w; col += 1) {
          const ci = index[k * w + col];
          if (ci === transparent) continue;
          const at = ((y0 + row) * W + (x0 + col)) * 4;
          pixels[at] = table[ci * 3];
          pixels[at + 1] = table[ci * 3 + 1];
          pixels[at + 2] = table[ci * 3 + 2];
          pixels[at + 3] = 255;
        }
      });
      return { width: W, height: H, pixels };
    } else {
      break;
    }
  }
  throw new Error('GIF 에서 프레임을 못 찾았다');
}

/** 보이는 칸(알파 > 0)만 둘러싼 네모. */
function opaqueBox({ width, height, pixels }) {
  let x0 = width, y0 = height, x1 = -1, y1 = -1;
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      if (pixels[(y * width + x) * 4 + 3] === 0) continue;
      x0 = Math.min(x0, x); y0 = Math.min(y0, y);
      x1 = Math.max(x1, x + 1); y1 = Math.max(y1, y + 1);
    }
  }
  return { x0, y0, x1, y1 };
}

const MASCOT_PATH = resolve(dirname(fileURLToPath(import.meta.url)), '..', 'app', 'assets', 'mascots', 'idle.gif');
const MASCOT = gifFirstFrame(readFileSync(MASCOT_PATH));
const MASCOT_BOX = opaqueBox(MASCOT);

/**
 * 한 장 그린다.
 *
 * @param {number} S      한 변 크기
 * @param {object} opts
 * @param {number} opts.fill  마스코트가 차지할 가로 비율 (맥과 같은 0.70, 작은 크기에서는 키운다)
 */
function draw(S, { fill }) {
  const CARD_R = 0.22 * S;

  // GIF 캔버스는 아래로 치우쳐 있어 보이는 칸만 잘라 가운데 얹는다.
  const bw = MASCOT_BOX.x1 - MASCOT_BOX.x0;
  const bh = MASCOT_BOX.y1 - MASCOT_BOX.y0;
  const scale = (fill * S) / bw;
  const MX = (S - bw * scale) / 2;
  const MY = (S - bh * scale) / 2;

  /** 이 점의 마스코트 색. 픽셀 아트라 가장 가까운 칸을 그대로 쓴다. */
  const mascotAt = (x, y) => {
    const u = Math.floor((x - MX) / scale);
    const v = Math.floor((y - MY) / scale);
    if (u < 0 || v < 0 || u >= bw || v >= bh) return null;
    const at = ((MASCOT_BOX.y0 + v) * MASCOT.width + (MASCOT_BOX.x0 + u)) * 4;
    if (MASCOT.pixels[at + 3] === 0) return null;
    return [MASCOT.pixels[at], MASCOT.pixels[at + 1], MASCOT.pixels[at + 2], 255];
  };

  const sample = (x, y) => {
    let c = [0, 0, 0, 0];
    const edge = roundedRect(x, y, 0, 0, S, S, CARD_R);
    if (edge > 0) return c;
    c = over(c, BASE);
    // 테두리 — 찾으면 보이고, 안 찾으면 안 보인다.
    if (edge > -Math.max(1, S / 85)) c = over(c, BORDER);
    const m = mascotAt(x, y);
    if (m) c = over(c, m);
    return c;
  };

  const SUB = 3;   // 부드러운 가장자리 — 칸마다 3×3 으로 재서 평균 낸다
  const pixels = Buffer.alloc(S * S * 4);
  for (let y = 0; y < S; y += 1) {
    for (let x = 0; x < S; x += 1) {
      let r = 0, g = 0, b = 0, a = 0;
      for (let sy = 0; sy < SUB; sy += 1) {
        for (let sx = 0; sx < SUB; sx += 1) {
          const c = sample(x + (sx + 0.5) / SUB, y + (sy + 0.5) / SUB);
          // 미리 곱해서 더한다 — 안 그러면 투명한 칸의 색이 가장자리로 새어 나온다.
          const w = c[3] / 255;
          r += c[0] * w; g += c[1] * w; b += c[2] * w; a += c[3];
        }
      }
      const n = SUB * SUB;
      const alpha = a / n;
      const i = (y * S + x) * 4;
      const unmul = alpha > 0 ? (v) => Math.round((v / n) * (255 / alpha)) : () => 0;
      pixels[i] = Math.min(255, unmul(r));
      pixels[i + 1] = Math.min(255, unmul(g));
      pixels[i + 2] = Math.min(255, unmul(b));
      pixels[i + 3] = Math.round(alpha);
    }
  }
  return pixels;
}

// ── PNG ──────────────────────────────────────────────────────────────────────

const CRC_TABLE = (() => {
  const table = new Int32Array(256);
  for (let n = 0; n < 256; n += 1) {
    let c = n;
    for (let k = 0; k < 8; k += 1) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    table[n] = c;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (const byte of buf) c = CRC_TABLE[(c ^ byte) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function chunk(type, data) {
  const head = Buffer.alloc(4);
  head.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type, 'latin1'), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(body));
  return Buffer.concat([head, body, crc]);
}

function png(S, pixels) {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(S, 0);
  ihdr.writeUInt32BE(S, 4);
  ihdr[8] = 8;    // 8비트
  ihdr[9] = 6;    // RGBA
  // 나머지(압축·필터·인터레이스)는 0 이 정본이다.

  // 줄마다 «필터 없음»(0) 을 앞에 붙인다.
  const raw = Buffer.alloc(S * (S * 4 + 1));
  for (let y = 0; y < S; y += 1) {
    raw[y * (S * 4 + 1)] = 0;
    pixels.copy(raw, y * (S * 4 + 1) + 1, y * S * 4, (y + 1) * S * 4);
  }

  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}

// ── 만들기 ───────────────────────────────────────────────────────────────────

const OUT = resolve(dirname(fileURLToPath(import.meta.url)), '..', 'build');
mkdirSync(OUT, { recursive: true });

const files = [
  // electron-builder 는 256 이상을 요구한다.
  ['icon.png', 512, { fill: 0.70 }],
];

for (const [name, size, opts] of files) {
  const buf = png(size, draw(size, opts));
  writeFileSync(join(OUT, name), buf);
  console.log(`✅ ${name.padEnd(18)} ${size}×${size}  ${(buf.length / 1024).toFixed(1)}KB`);
}

// ── ICO ──────────────────────────────────────────────────────────────────────

/**
 * **바로가기는 `.ico` 를 원한다.** `.png` 를 주면 아이콘이 안 나온다(빈 문서로 보인다).
 *
 * Vista 이후의 ICO 는 칸마다 PNG 를 그대로 품을 수 있어서, 위에서 쓴 PNG 만들기를
 * 그대로 재활용한다 — 별도 인코더가 필요 없다. 작은 칸을 따로 그리는 이유는,
 * 256 한 장만 넣고 줄이면 16px 에서 뭉개지기 때문이다.
 */
const ICO_SIZES = [16, 32, 48, 256];
const entries = ICO_SIZES.map((size) => ({
  size,
  // 16·32 에서는 여백이 아깝다 — 그 크기에서는 마스코트를 키운다.
  data: png(size, draw(size, { fill: size <= 32 ? 0.86 : 0.70 })),
}));

const ICO_HEADER = 6;
const ICO_ENTRY = 16;
let offset = ICO_HEADER + ICO_ENTRY * entries.length;

const head = Buffer.alloc(ICO_HEADER);
head.writeUInt16LE(0, 0);                 // 예약
head.writeUInt16LE(1, 2);                 // 1 = 아이콘
head.writeUInt16LE(entries.length, 4);

const dir = Buffer.concat(entries.map(({ size, data }) => {
  const e = Buffer.alloc(ICO_ENTRY);
  // 256 은 0 으로 적는다 — 한 바이트라 256 이 안 들어간다.
  e[0] = size >= 256 ? 0 : size;
  e[1] = size >= 256 ? 0 : size;
  e[2] = 0;                               // 팔레트 색 수 (트루컬러라 0)
  e[3] = 0;                               // 예약
  e.writeUInt16LE(1, 4);                  // 색 평면
  e.writeUInt16LE(32, 6);                 // 비트 수
  e.writeUInt32LE(data.length, 8);
  e.writeUInt32LE(offset, 12);
  offset += data.length;
  return e;
}));

const ico = Buffer.concat([head, dir, ...entries.map((e) => e.data)]);
writeFileSync(join(OUT, 'icon.ico'), ico);
console.log(`✅ ${'icon.ico'.padEnd(18)} ${ICO_SIZES.join('·')}  ${(ico.length / 1024).toFixed(1)}KB`);
