import test from 'node:test';
import assert from 'node:assert/strict';
import * as q from '../src/ask-queue.js';
import { parseSettings, clampInterval, withGif, widgetState } from '../src/settings.js';

const req = (pane, backend = 'wsl', question = 'proceed?') => ({
  backend,
  pane: { id: pane, displayName: 'repo' },
  prompt: { question, options: [{ number: 1, label: 'Yes', isSelected: true }] },
});

test('먼저 온 것이 앞이다 — 기다린 사람을 뒤로 밀지 않는다', () => {
  let queue = q.createQueue();
  queue = q.observe(queue, [req('%1')], 100);
  queue = q.observe(queue, [req('%1'), req('%2')], 200);
  assert.deepEqual(q.items(queue).map((r) => r.pane.id), ['%1', '%2']);
  assert.equal(q.waitingCount(queue), 1);
});

test('관측에 없으면 사라진 것 — 사용자가 터미널에서 직접 답했다', () => {
  let queue = q.createQueue();
  queue = q.observe(queue, [req('%1'), req('%2')], 100);
  queue = q.observe(queue, [req('%2')], 200);
  assert.deepEqual(q.items(queue).map((r) => r.pane.id), ['%2']);
});

test('답한 건은 즉시 빠지고 잠시 억제된다', () => {
  let queue = q.createQueue();
  queue = q.observe(queue, [req('%1')], 0);
  queue = q.resolve(queue, 'wsl:%1', 0);
  queue = q.observe(queue, [req('%1')], 500);
  assert.equal(q.items(queue).length, 0, '억제 창 안에서는 다시 뜨지 않는다');
  queue = q.observe(queue, [req('%1')], 5000);
  assert.equal(q.items(queue).length, 1, '억제가 풀리면 진짜 새 물음이다');
});

test('터미널이 달라도 같은 번호면 남남이다', () => {
  let queue = q.createQueue();
  queue = q.observe(queue, [req('1', 'wsl'), req('1', 'native')], 100);
  assert.equal(q.items(queue).length, 2);
  queue = q.resolve(queue, 'wsl:1', 100);
  assert.deepEqual(q.items(queue).map(q.requestId), ['native:1']);
});

test('한 터미널의 관측은 그 터미널 것만 바꾼다', () => {
  let queue = q.createQueue();
  queue = q.observeFrom(queue, [req('%1', 'wsl')], 'wsl', 100);
  queue = q.observeFrom(queue, [req('9', 'native')], 'native', 100);
  queue = q.observeFrom(queue, [], 'wsl', 101);
  assert.deepEqual(q.items(queue).map(q.requestId), ['native:9'], '느린 쪽 카드가 사라지면 안 된다');
});

test('설정 — 빠진 열쇠는 기본값, 깨진 파일도 앱을 막지 않는다', () => {
  assert.deepEqual(parseSettings('{}').gifs, {});
  assert.equal(parseSettings('{}').pollInterval, 2);
  assert.equal(parseSettings('이건 JSON 이 아니다').pollInterval, 2);
  assert.equal(parseSettings('{"distro":"Ubuntu"}').distro, 'Ubuntu');
});

test('설정 — 손으로 쓴 주기는 범위를 잡는다', () => {
  assert.equal(clampInterval(0), 0.5);
  assert.equal(clampInterval(9999), 30);
  assert.equal(clampInterval(3), 3);
  assert.equal(parseSettings('{"pollInterval":0}').pollInterval, 0.5);
});

test('설정 — 빈 경로는 지정 안 함과 같다', () => {
  const on = withGif(parseSettings('{}'), 'idle', 'C:\\x.gif');
  assert.equal(on.gifs.idle, 'C:\\x.gif');
  assert.equal(withGif(on, 'idle', '').gifs.idle, undefined);
  assert.equal(parseSettings('{"gifs":{"idle":""}}').gifs.idle, undefined);
});

test('상태는 기다리는 건수가 정한다', () => {
  assert.equal(widgetState(0), 'idle');
  assert.equal(widgetState(1), 'asking');
  assert.equal(widgetState(5), 'queued');
});
