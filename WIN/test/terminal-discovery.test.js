import test from 'node:test';
import assert from 'node:assert/strict';
import { discoverDistributions } from '../app/terminal-discovery.js';
import { decodeWslOutput } from '../src/decode.js';

test('설치 목록만 제한된 프로세스로 조회하고 UTF16 이름·중복을 처리한다', async () => {
  const calls = [];
  const result = await discoverDistributions(async (command, limits) => {
    calls.push({ command, limits });
    return { ok: true, out: decodeWslOutput(Buffer.from('Ubuntu\r\n개발\r\nUbuntu\r\n', 'utf16le')) };
  });
  assert.deepEqual(result, { status: 'ready', names: ['Ubuntu', '개발'] });
  assert.deepEqual(calls, [{ command: { executable: 'wsl.exe', arguments: ['--list', '--quiet'] },
    limits: { timeoutMs: 3000, maxBytes: 65536 } }]);
});
test('빈 설치 목록과 조회 실패는 구별하며 오류 원문을 노출하지 않는다', async () => {
  assert.deepEqual(await discoverDistributions(async () => ({ ok: true, out: '\r\n' })), { status: 'ready', names: [] });
  assert.deepEqual(await discoverDistributions(async () => ({ ok: false, out: 'error', err: 'private path' })), { status: 'failed', names: [] });
  assert.deepEqual(await discoverDistributions(async () => { throw Error('private path'); }), { status: 'failed', names: [] });
});
