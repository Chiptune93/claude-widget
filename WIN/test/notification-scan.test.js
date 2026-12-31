import test from 'node:test';
import assert from 'node:assert/strict';
import { NotificationScanPlan, applyCaptureResult } from '../src/notification-scan.js';
import { createQueue, observe, items } from '../src/ask-queue.js';
const card = (id) => ({ backend: 'wsl', pane: { id }, prompt: {} });
test('명시된 배포판의 신호만 부분 캡처하고 불명확한 매핑은 전체 확인한다', () => {
  const plan = new NotificationScanPlan();
  plan.next([], 0, 2000);
  plan.signal({ pane: '%1', distro: 'Other' }, 'Ubuntu', 100);
  assert.equal(plan.next([], 100, 2000), null);
  plan.signal({ pane: '%2', distro: 'Ubuntu' }, 'Ubuntu', 100);
  assert.deepEqual(plan.next([], 100, 2000).panes, ['%2']);
  plan.signal({ pane: '%3', distro: '' }, 'Ubuntu', 200);
  assert.equal(plan.next([], 200, 2000).full, true);
});
test('렌더 전 신호는 제한 재시도하며 처리 중 새 신호는 보존한다', () => {
  const plan = new NotificationScanPlan();
  plan.next([], 0, 2000);
  plan.signal({ pane: '%1', distro: 'Ubuntu' }, 'Ubuntu', 100);
  let task = plan.next([], 100, 2000);
  plan.signal({ pane: '%1', distro: 'Ubuntu' }, 'Ubuntu', 101);
  plan.complete(task, ['%1'], 102, 2000);
  assert.deepEqual(plan.next([], 102, 2000).panes, ['%1']);
  for (let i = 0; i < 3; i++) { task = plan.next([], 102 + i * 2000, 2000); plan.complete(task, [], 102 + i * 2000, 2000); }
  assert.equal(plan.next([], 6103, 2000), null);
});
test('대기 카드는 기존 간격으로 확인하고 전체 보조 스캔은15초다', () => {
  const plan = new NotificationScanPlan();
  assert.equal(plan.next([], 0, 2000).full, true);
  assert.equal(plan.next([], 2000, 2000), null);
  assert.deepEqual(plan.next(['%1'], 2000, 2000).panes, ['%1']);
  assert.equal(plan.next([], 14999, 2000), null);
  assert.equal(plan.next([], 15000, 2000).full, true);
});
test('부분 스캔은 다른 카드와 읽기 실패를 보존하고 직접 답한 카드를 제거한다', () => {
  const queue = observe(createQueue(), [card('%1'), card('%2')]);
  const result = { reachable: true, requests: [], scannedPaneIds: ['%1'], failedPaneIds: [] };
  assert.deepEqual(items(applyCaptureResult(queue, result)).map((r) => r.pane.id), ['%2']);
  assert.equal(items(applyCaptureResult(queue, { ...result, failedPaneIds: ['%1'] })).length, 2);
});

import { scanOnce } from '../app/scan.js';
import { parseRecord } from '../src/spool.js';
test('대상 부분 스캔은 다른 페인을 캡처하지 않고 사라진 대상도 관측 범위로 반환한다', async () => {
  const calls = [];
  const run = async ({ arguments: args }) => {
    calls.push(args);
    if (args.includes('list-panes')) return { ok: true, out: 'work\t%1\tclaude\t/work\nwork\t%2\tclaude\t/work' };
    return { ok: true, out: '' };
  };
  const result = await scanOnce(run, 'Ubuntu', ['%1', '%3']);
  assert.deepEqual(result.scannedPaneIds, ['%1', '%3']);
  assert.deepEqual(result.panes.map((p) => p.id), ['%1']);
  assert.equal(calls.slice(1).some((args) => args.includes('%2')), false);
  assert.deepEqual(result.requests, []);
});
test('명시하지 않은 distro는 추측하지 않고 전체 캡처 재시도3회로 끝낸다', () => {
  const plan = new NotificationScanPlan();
  plan.next([], 0, 2000);
  plan.signal({ pane: '%1', distro: 'Ubuntu' }, '', 100);
  for (let index = 0; index < 3; index++) {
    const task = plan.next([], 100 + index * 2000, 2000);
    assert.equal(task.full, true);
    plan.complete(task, [], 100 + index * 2000, 2000);
  }
  assert.equal(plan.next([], 6100, 2000), null);
});
test('알림 스풀의 배포판 정보를 유지하며 구형 기록은 미지정으로 읽는다', () => {
  const record = { schema: 1, pane: '%1', ts: 10, hook: { notification_type: 'permission_prompt' } };
  assert.equal(parseRecord(JSON.stringify({ ...record, distro: 'Ubuntu' })).distro, 'Ubuntu');
  assert.equal(parseRecord(JSON.stringify(record)).distro, '');
});

import { mkdtempSync, writeFileSync, rmSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { consumeSpool } from '../app/spool-store.js';
test('시작 기록의 승인은 이력 성공까지 보류하고 그동안 새 알림을 처리한다', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'askbox-signal-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const record = (pane) => JSON.stringify({ schema: 1, pane, ts: Date.now() / 1000, distro: 'Ubuntu', hook: {} });
  writeFileSync(join(dir, 'first.json'), record('%1'));
  const startup = await consumeSpool(dir, [], false);
  assert.equal(startup.records.length, 1);
  writeFileSync(join(dir, 'second.json'), record('%2'));
  const live = await consumeSpool(dir, [], false, new Set(startup.paths));
  assert.deepEqual(live.records.map((r) => r.pane), ['%2']);
  await live.acknowledge();
  assert.equal(readdirSync(dir).length, 1);
  const recovered = await consumeSpool(dir, [], false);
  assert.deepEqual(recovered.records.map((r) => r.pane), ['%1']);
  await startup.acknowledge();
  assert.equal(readdirSync(dir).length, 0);
});

test('알림 재시도는3초 이내이며 대기 카드 간격은 설정을 유지한다', () => {
  const plan = new NotificationScanPlan();
  plan.next([], 0, 30000);
  plan.signal({ pane: '%1', distro: 'Ubuntu' }, 'Ubuntu', 100);
  const first = plan.next([], 100, 30000);
  plan.complete(first, [], 100, 30000);
  assert.equal(plan.next(['%2'], 3099, 30000), null);
  assert.deepEqual(plan.next(['%2'], 3100, 30000).panes, ['%1']);
});
