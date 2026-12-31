import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, existsSync, readdirSync, rmSync, readFileSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { run } from '../app/runner.js';
import { consumeSpool } from '../app/spool-store.js';
import { saveSettings } from '../app/settings-store.js';
import { appendEntry } from '../app/history-store.js';
import { makeEntry } from '../src/history.js';

const temp = async (fn) => {
  const dir = mkdtempSync(join(tmpdir(), 'askbox-win-test-'));
  try { return await fn(dir); } finally { rmSync(dir, { recursive: true, force: true }); }
};
const record = (pane) => JSON.stringify({ pane, ts: Date.now() / 1000, hook: { message: '질문', notification_type: 'permission_prompt' } });

test('실행기는 성공·시간초과·출력상한·취소를 구분하고 완료된다', async () => {
  const invoke = (script) => ({ executable: process.execPath, arguments: ['-e', script] });
  assert.equal((await run(invoke("process.stdout.write('안녕')"))).out, '안녕');
  const timeout = await run(invoke('setInterval(() => {}, 1000)'), { timeoutMs: 30 });
  assert.equal(timeout.ok, false);
  assert.match(timeout.err, /시간 제한/);
  const overflow = await run(invoke("process.stdout.write('x'.repeat(1000))"), { maxBytes: 10 });
  assert.equal(overflow.ok, false);
  assert.match(overflow.err, /출력 크기 제한/);
  const controller = new AbortController();
  controller.abort();
  const cancelled = await run(invoke('setInterval(() => {}, 1000)'), { signal: controller.signal });
  assert.equal(cancelled.ok, false);
  assert.match(cancelled.err, /취소/);
  const missing = await run({ executable: 'askbox-no-such-program', arguments: [] }, { signal: controller.signal });
  assert.equal(missing.ok, false);
  assert.match(missing.err, /취소/);
});

test('스풀은 확보한 파일만 확인 후 지우며, 같은 이름의 새 기록을 보존한다', () => temp(async (dir) => {
  const path = join(dir, 'one.json');
  writeFileSync(path, record('%1'));
  const first = await consumeSpool(dir, new Set(), false);
  assert.deepEqual(first.records.map((r) => r.pane), ['%1']);
  writeFileSync(path, record('%2'));
  await first.acknowledge();
  assert.equal(existsSync(path), true);
  const second = await consumeSpool(dir, new Set(), false);
  assert.deepEqual(second.records.map((r) => r.pane), ['%2']);
  await second.acknowledge();
  assert.deepEqual(readdirSync(dir), []);
}));

test('스풀은 충돌 없이 이전 확보 파일을 복구한다', () => temp(async (dir) => {
  writeFileSync(join(dir, 'one.json'), record('%1'));
  await consumeSpool(dir, new Set(), false);
  writeFileSync(join(dir, 'one.json'), record('%2'));
  const recovered = await consumeSpool(dir, new Set(), false);
  assert.deepEqual(new Set(recovered.records.map((r) => r.pane)), new Set(['%1', '%2']));
  await recovered.acknowledge();
  assert.deepEqual(readdirSync(dir), []);
}));

test('설정은 검증한 JSON을 원자 교체하고 임시 파일을 남기지 않는다', () => temp(async (dir) => {
  const path = join(dir, 'settings.json');
  await saveSettings(path, { distro: 'Ubuntu', pollInterval: 2 });
  assert.equal(JSON.parse(readFileSync(path, 'utf8')).distro, 'Ubuntu');
  assert.deepEqual(readdirSync(dir), ['settings.json']);
}));

test('새 기록은 제한된 권한으로 쓰고 자유입력 원문은 보존하지 않는다', () => temp(async (dir) => {
  const path = join(dir, 'history.jsonl');
  const result = await appendEntry(path, makeEntry({
    kind: 'answered', pane: '%1', place: '프로젝트', question: '입력?', choice: null, choiceNumber: 4,
  }));
  assert.equal(result.written, true);
  assert.equal(result.trimmed, true);
  const saved = readFileSync(path, 'utf8');
  assert.match(saved, /"choice":null/);
  if (process.platform !== 'win32') assert.equal(statSync(path).mode & 0o777, 0o600);
}));
