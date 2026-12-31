import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, writeFile, rename, rm, mkdir, readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { setTimeout as delay } from 'node:timers/promises';
import { SpoolWatcher } from '../app/spool-watcher.js';
import { saveSettings, loadSettings } from '../app/settings-store.js';
import { appendEntry, recentEntries } from '../app/history-store.js';
import { NotificationScanPlan } from '../src/notification-scan.js';
async function root(t) { const p = await mkdtemp(join(tmpdir(), 'widget-async-')); t.after(() => rm(p, { recursive: true, force: true })); return p; }
// 느린 러너에서도 기다린다 — 800ms 로는 CI 에서 모자랐다. 끝내 안 오면 그때 실패한다.
async function until(predicate) { for (let i = 0; i < 500; i++) { if (predicate()) return; await delay(10); } assert.fail('감시 이벤트가 도착하지 않았습니다'); }
test('설정 동시 저장은 호출 순서대로 적용하며 기록 동시 추가는 유실하지 않는다', async (t) => {
  const p = await root(t);
  const setting = join(p, 'settings.json');
  await Promise.all(Array.from({ length: 12 }, (_, n) => saveSettings(setting, { distro: `d${n}`, pollInterval: 2 })));
  assert.equal((await loadSettings(setting)).distro, 'd11');
  const history = join(p, 'history.jsonl');
  await Promise.all(Array.from({ length: 30 }, (_, at) => appendEntry(history, { at, kind: 'answered' })));
  assert.equal((await recentEntries(history, 40)).length, 30);
});
test('watcher는 atomic rename·burst를 받고 디렉터리 재생성 뒤 복구하며 stop 뒤 호출하지 않는다', async (t) => {
  const p = await root(t); const dir = join(p, 'pending'); let calls = 0;
  const watcher = new SpoolWatcher(dir, async () => { calls++; await delay(15); }, { debounceMs: 15, recoveryMs: 80 });
  t.after(() => watcher.stop()); await watcher.start(); await until(() => calls > 0);
  const baseline = calls;
  for (let n = 0; n < 5; n++) { await writeFile(join(dir, '.tmp'), '{}'); await rename(join(dir, '.tmp'), join(dir, `${n}.json`)); }
  await until(() => calls > baseline);
  // watcher 의 복구가 먼저 다시 만들 수 있다 — 이미 있으면 그대로 쓴다(CI 에서 EEXIST, 2026-09-29).
  await rm(dir, { recursive: true }); await mkdir(dir, { recursive: true });
  await writeFile(join(dir, 'new.json'), '{}');
  const before = calls; await until(() => calls > before);
  watcher.stop(); await delay(30); const stopped = calls;
  await writeFile(join(dir, 'stopped.json'), '{}'); await delay(120);
  assert.equal(calls, stopped);
  await watcher.start(); await until(() => calls > stopped);
});
test('알림 종류와 deadline은 불필요한 캡처를 만들지 않는다', () => {
  const plan = new NotificationScanPlan(); plan.next([], 0, 2000);
  for (const kind of ['idle_prompt', 'auth_success', 'unknown']) plan.signal({ kind, pane: '%1', distro: 'Ubuntu' }, 'Ubuntu', 10);
  assert.equal(plan.deadline([], 10), 15000);
  for (const kind of ['permission_prompt', 'elicitation_dialog', 'elicitation_url_dialog', 'agent_needs_input', 'worker_permission_prompt', null]) {
    plan.signal({ kind, pane: '%1', distro: 'Ubuntu' }, 'Ubuntu', 100);
    assert.equal(plan.deadline([], 100), 100);
  }
});

import { runtimeDiagnostics } from '../app/diagnostics.js';
import { serialFile, drainFiles } from '../app/file-queue.js';
test('실패한 저장 뒤에도 다음 작업과 종료 대기는 정상 완료한다', async () => {
  const order = [];
  const first = serialFile('test-sequence', async () => { await delay(5); order.push(1); throw new Error('실패'); });
  const second = serialFile('test-sequence', async () => { order.push(2); return true; });
  await assert.rejects(first);
  await drainFiles();
  assert.equal(await second, true);
  assert.deepEqual(order, [1, 2]);
});
test('watcher 처리 중 수신과 재시작은 후속 읽기로 전달하며 오류 뒤 재연결한다', async (t) => {
  const p = await root(t); let release; let calls = 0;
  const gate = new Promise((resolve) => { release = resolve; });
  const watcher = new SpoolWatcher(join(p, 'pending'), async () => { calls++; if (calls === 1) await gate; }, { debounceMs: 5, recoveryMs: 60 });
  t.after(() => watcher.stop()); await watcher.start(); await until(() => calls === 1);
  watcher.stop(); await watcher.start(); release();
  await until(() => calls >= 2);
  watcher.watcher.emit('error', Object.assign(new Error('감시 실패'), { code: 'EPERM' }));
  assert.equal(watcher.status, '복구 대기');
  await until(() => watcher.status === '감시 중');
  watcher.stop(); await watcher.idle();
});
test('진단은 실제 빌드 정보와 무수신 상태를 구분하고 민감 필드는 내보내지 않는다', () => {
  const data = { version: '0.1.0', packaged: false, buildInfo: { builtAt: '2026-09-24T00:00:00Z' },
    watcher: { status: '감시 중' }, question: '원문', lastFailure: { at: 1, code: 'SCAN_FAILED', message: '원문' } };
  const source = runtimeDiagnostics(data);
  assert.equal(source.build, '소스 실행'); assert.equal(source.lastSignalAt, null);
  assert.equal(source.terminalConnected, null); assert.equal(JSON.stringify(source).includes('원문'), false);
  assert.equal(runtimeDiagnostics({ ...data, packaged: true }).build, '2026-09-24T00:00:00.000Z');
  assert.equal(runtimeDiagnostics({ ...data, packaged: true, buildInfo: null }).build, '빌드 시각 미기록');
});

test('watcher는 복구 주기를 기다리지 않고 atomic 알림을 debounce해 받는다', async (t) => {
  const p = await root(t); const dir = join(p, 'pending'); let calls = 0;
  const watcher = new SpoolWatcher(dir, async () => { calls++; }, { debounceMs: 15, recoveryMs: 5000 });
  t.after(() => watcher.stop()); await watcher.start(); await until(() => calls > 0);
  assert.equal(watcher.status, '감시 중');
  const before = calls;
  for (let n = 0; n < 8; n++) { await writeFile(join(dir, '.tmp'), '{}'); await rename(join(dir, '.tmp'), join(dir, `${n}.json`)); }
  await until(() => calls > before);
  assert.ok(calls - before <= 2);
});
test('watcher의 이전 읽기는 재시작 후 유효하지 않으며 정상 close도 재연결한다', async (t) => {
  const p = await root(t); const contexts = [];
  const watcher = new SpoolWatcher(join(p, 'pending'), async (context) => { contexts.push(context); }, { debounceMs: 5, recoveryMs: 50 });
  t.after(() => watcher.stop()); await watcher.start(); await until(() => contexts.length > 0);
  const previous = contexts[0]; assert.equal(previous.isCurrent(), true);
  await watcher.start(); assert.equal(previous.isCurrent(), false);
  watcher.watcher.close();
  await until(() => watcher.watcher === null);
  await until(() => watcher.status === '감시 중' && watcher.watcher !== null);
});
