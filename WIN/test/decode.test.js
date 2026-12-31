/**
 * `wsl.exe` 출력 디코딩 규칙.
 *
 * 윈도우 기계 없이도 덮을 수 있는 부분이다 — 재는 것은 바이트이지 OS 가 아니다.
 * 2026-09-22 실측에서 깨진 그 메시지를 그대로 넣어, 같은 실패가 돌아오면 여기서 잡힌다.
 */
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { decodeWslOutput, detectWslEncoding } from '../src/decode.js';

// 실측에서 깨졌던 메시지. 이 한 줄이 이 파일의 이유다.
const WSL_ERROR_KO = 'Linux용 Windows 하위 시스템이 설치되어 있지 않습니다.';

test('wsl.exe 자신의 UTF-16LE 메시지를 그대로 되돌린다', () => {
  const raw = Buffer.from(WSL_ERROR_KO, 'utf16le');
  assert.equal(decodeWslOutput(raw), WSL_ERROR_KO);
  assert.equal(detectWslEncoding(raw), 'utf16le');
});

test('옛 방식(utf8 로 읽고 NUL 제거)은 같은 입력을 깨뜨린다 — 회귀 증거', () => {
  const raw = Buffer.from(WSL_ERROR_KO, 'utf16le');
  const old = raw.toString('utf8').replace(/\0/g, '');
  assert.notEqual(old, WSL_ERROR_KO);
  assert.ok(old.includes('�'), '깨진 글자(U+FFFD)가 섞여 사유를 읽을 수 없었다');
  assert.ok(!decodeWslOutput(raw).includes('�'));
});

test('ASCII 배포판 목록 — 옛 방식이 우연히 통과하던 자리', () => {
  const raw = Buffer.from('Ubuntu\r\ndocker-desktop\r\n', 'utf16le');
  const lines = decodeWslOutput(raw).split(/\r?\n/).filter(Boolean);
  assert.deepEqual(lines, ['Ubuntu', 'docker-desktop']);
});

test('한글 배포판 이름도 살아 남는다', () => {
  const raw = Buffer.from('우분투-작업\r\n', 'utf16le');
  assert.deepEqual(decodeWslOutput(raw).split(/\r?\n/).filter(Boolean), ['우분투-작업']);
});

test('자식(tmux)의 UTF-8 출력은 건드리지 않는다 — 한글 경로와 CRLF 포함', () => {
  const line = '%3\t/Users/user/작업 폴더\tclaude\t1\r\n';
  const raw = Buffer.from(line, 'utf8');
  assert.equal(decodeWslOutput(raw), line);
  assert.equal(detectWslEncoding(raw), 'utf8');
});

test('BOM 은 글자로 새어 나오지 않는다', () => {
  const utf16 = Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from('Ubuntu', 'utf16le')]);
  assert.equal(decodeWslOutput(utf16), 'Ubuntu');
  const utf8 = Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from('Ubuntu', 'utf8')]);
  assert.equal(decodeWslOutput(utf8), 'Ubuntu');
});

test('빈 출력·없는 출력은 빈 문자열이다 — 판정이 예외로 죽지 않는다', () => {
  assert.equal(decodeWslOutput(Buffer.alloc(0)), '');
  assert.equal(decodeWslOutput(null), '');
  assert.equal(decodeWslOutput(undefined), '');
  assert.equal(detectWslEncoding(Buffer.alloc(0)), 'empty');
});

test('이미 글자로 받은 것은 두 번 디코딩하지 않는다', () => {
  assert.equal(decodeWslOutput('이미 글자'), '이미 글자');
});
