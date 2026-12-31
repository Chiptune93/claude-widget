/**
 * **`wsl.exe` 가 뱉은 바이트를 글자로 되돌린다.**
 *
 * 두 종류가 한 파이프로 섞여 나온다 — 성질이 다르다.
 *
 * | 무엇이 쓴 것 | 인코딩 | 예 |
 * | --- | --- | --- |
 * | **`wsl.exe` 자신** | **UTF-16LE** | `-l` 배포판 목록 · 오류 메시지 |
 * | `wsl -e` 로 띄운 자식 | UTF-8 | `tmux list-panes` 출력 |
 *
 * 하나로 정해 읽으면 반드시 한쪽이 깨진다. 실제로 그랬다 — 2026-09-22 윈도우 첫
 * 실측에서 probe 가 `utf8` 로 읽고 NUL 만 털어내는 바람에, 「WSL 이 설치되어 있지
 * 않습니다」 라는 **실패 사유가 `L i n u x ?? W i n d o w s` 로 깨져** 재는 사람이
 * 왜 멈췄는지 읽지 못했다. 멈춘 것은 맞았고, 읽히지 않은 것이 문제였다.
 *
 * 배포판 이름이 ASCII 면 우연히 통과하던 것이 이 실수를 오래 숨겼다
 * (`U\0b\0u\0n\0t\0u\0` → NUL 제거 → `Ubuntu`). 한글이 섞이는 순간 드러난다.
 *
 * **그래서 정하지 않고 바이트를 보고 가른다.** UTF-8 로 쓰인 터미널 출력에는 NUL
 * 바이트가 없다 — 있으면 UTF-16LE 다. 이 한 줄이 판정의 전부이고, 규칙이라 맥에서도
 * 테스트로 덮인다(`test/decode.test.js`).
 *
 * 실행하는 자리가 늘어나도(probe · 앞으로 만들 창) **이 함수 하나만 쓴다.**
 * 파서와 픽스처를 두 판이 공유하는 것과 같은 이유다 — 판정이 두 벌이 되면 갈린다.
 */

const BOM_UTF16LE = [0xff, 0xfe];
const BOM_UTF8 = [0xef, 0xbb, 0xbf];

const startsWith = (buffer, bytes) =>
  buffer.length >= bytes.length && bytes.every((byte, i) => buffer[i] === byte);

/**
 * @param {Buffer|string|null|undefined} raw `spawnSync(..., { encoding: 'buffer' })` 의 stdout/stderr
 * @returns {string} 글자. 판정에 실패할 여지가 없도록 빈 입력은 빈 문자열이다.
 */
export function decodeWslOutput(raw) {
  if (raw == null) return '';
  // 이미 글자면 그대로 둔다 — 두 번 디코딩하면 오히려 깨진다.
  if (typeof raw === 'string') return raw;
  if (raw.length === 0) return '';

  if (startsWith(raw, BOM_UTF16LE)) return raw.subarray(2).toString('utf16le');
  if (startsWith(raw, BOM_UTF8)) return raw.subarray(3).toString('utf8');

  // NUL 이 하나라도 있으면 UTF-16LE 다. UTF-8 터미널 출력에는 NUL 이 없다.
  return raw.includes(0x00) ? raw.toString('utf16le') : raw.toString('utf8');
}

/**
 * 어느 인코딩으로 읽혔는지 **보고용**. 재는 도구가 「무엇으로 읽었나」 를 남길 수
 * 있어야 다음 사람이 판정을 의심할 수 있다.
 * @returns {'utf16le'|'utf8'|'empty'}
 */
export function detectWslEncoding(raw) {
  if (raw == null || typeof raw === 'string' || raw.length === 0) return 'empty';
  if (startsWith(raw, BOM_UTF16LE)) return 'utf16le';
  if (startsWith(raw, BOM_UTF8)) return 'utf8';
  return raw.includes(0x00) ? 'utf16le' : 'utf8';
}
