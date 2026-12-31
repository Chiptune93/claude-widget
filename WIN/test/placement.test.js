import { test } from 'node:test';
import assert from 'node:assert/strict';

import { placementFor, screenContaining, DEFAULT_PLACEMENT } from '../src/placement.js';

const SCREEN = { x: 0, y: 0, width: 1920, height: 1040 };
const at = (x, y) => ({ x, y, width: 444, height: 200 });

test('오른쪽 아래 — 기본 자리는 왼쪽·위로 자란다', () => {
  assert.deepEqual(placementFor(at(1452, 816), SCREEN), DEFAULT_PLACEMENT);
});

test('**왼쪽 위로 끌면 방향이 뒤집힌다** — 안 뒤집으면 화면 밖으로 자란다', () => {
  assert.deepEqual(placementFor(at(24, 24), SCREEN), { growsLeft: false, growsUp: false });
});

test('오른쪽 위 · 왼쪽 아래도 각각 맞게 간다', () => {
  assert.deepEqual(placementFor(at(1452, 24), SCREEN), { growsLeft: true, growsUp: false });
  assert.deepEqual(placementFor(at(24, 816), SCREEN), { growsLeft: false, growsUp: true });
});

test('**y 는 아래로 자란다** — 맥과 부등호가 반대인 자리(베끼면 틀린다)', () => {
  // 화면 위쪽(y 가 작다) = 아래로 자란다.
  assert.equal(placementFor(at(900, 0), SCREEN).growsUp, false);
  // 화면 아래쪽(y 가 크다) = 위로 자란다.
  assert.equal(placementFor(at(900, 840), SCREEN).growsUp, true);
});

test('가운데에 걸치면 한쪽으로 정해진다 — 흔들리지 않는다', () => {
  const middle = placementFor({ x: 738, y: 420, width: 444, height: 200 }, SCREEN);
  assert.equal(typeof middle.growsLeft, 'boolean');
  assert.equal(typeof middle.growsUp, 'boolean');
  // 같은 입력이면 같은 답 — 바퀴마다 자리가 바뀌면 카드가 깜빡인다.
  assert.deepEqual(placementFor({ x: 738, y: 420, width: 444, height: 200 }, SCREEN), middle);
});

test('작업 영역이 원점이 아니어도 된다 — 보조 모니터는 x 가 음수일 수 있다', () => {
  const left = { x: -1920, y: 0, width: 1920, height: 1040 };
  assert.deepEqual(placementFor(at(-1900, 24), left), { growsLeft: false, growsUp: false });
  assert.deepEqual(placementFor(at(-500, 816), left), { growsLeft: true, growsUp: true });
});

test('점을 품은 화면을 고른다', () => {
  const screens = [SCREEN, { x: 1920, y: 0, width: 1280, height: 1000 }];
  assert.equal(screenContaining({ x: 100, y: 100 }, screens), screens[0]);
  assert.equal(screenContaining({ x: 2000, y: 100 }, screens), screens[1]);
});

test('**어느 화면에도 없으면 null** — 뗀 모니터의 자리를 그대로 쓰면 창이 사라진다', () => {
  assert.equal(screenContaining({ x: 5000, y: 5000 }, [SCREEN]), null);
  assert.equal(screenContaining({ x: 0, y: 0 }, []), null);
});
