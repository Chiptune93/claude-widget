/**
 * 훅이 남긴 기록의 규칙.
 *
 * **여기 쓰인 JSON 은 실제 훅이 뱉은 것과 같은 모양이다**(2026-09-23, `hook/askbox-hook.sh`
 * 를 WSL 에서 돌려 받은 것). 손으로 지어낸 모양으로 테스트하면 훅이 바뀌어도 여기는
 * 통과한다 — 그러면 덮은 것이 아니다.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
  parseRecord, missed, blocking, summary, isPermissionPrompt, MAX_AGE_MS,
} from '../src/spool.js';

/** 실제 훅이 뱉은 줄(페인·경로만 바꿨다). */
const REAL = '{"schema":1,"ts":1790099578.515198061,"pane":"%7","tmuxSession":"","hook":'
  + '{"session_id":"abc","cwd":"/root/일터/데모","hook_event_name":"Notification",'
  + '"message":"Claude needs your permission","notification_type":"permission_prompt"}}';

const at = (ms) => ({
  pane: '%1', session: 's', at: ms, message: '', kind: 'permission_prompt',
  cwd: '/w/x', displayName: 'x',
});

test('실제 훅 출력을 읽는다 — 한글 경로 포함', () => {
  const r = parseRecord(REAL);
  assert.equal(r.pane, '%7');
  assert.equal(r.kind, 'permission_prompt');
  assert.equal(r.message, 'Claude needs your permission');
  // 사람이 읽을 이름은 작업 폴더의 **마지막 조각**이다.
  assert.equal(r.displayName, '데모');
  // 초 단위로 오는 것을 밀리초로 바꿔 둔다 — 화면과 비교할 때 단위가 하나여야 한다.
  assert.equal(r.at, 1790099578.515198061 * 1000);
});

test('어긋난 파일은 버린다 — 손으로 건드린 것이 섞일 수 있다', () => {
  assert.equal(parseRecord('아무 글자'), null);
  assert.equal(parseRecord('[]'), null);
  assert.equal(parseRecord('{}'), null);
  assert.equal(parseRecord('{"pane":"%1"}'), null);              // ts 없음
  assert.equal(parseRecord('{"pane":"%1","ts":1}'), null);        // hook 없음
  assert.equal(parseRecord('{"pane":"","ts":1,"hook":{}}'), null); // 빈 페인
  assert.equal(parseRecord('{"pane":"%1","ts":"어제","hook":{}}'), null); // ts 가 글자
});

test('종류가 없어도 기록은 읽는다 — 유휴 알림에는 없을 수 있다', () => {
  const r = parseRecord('{"pane":"%1","ts":1,"hook":{"message":"기다리는 중"}}');
  assert.equal(r.kind, null);
  assert.equal(isPermissionPrompt(r), false);
});

test('cwd 가 없으면 세션 이름으로 대신한다 — 빈 이름을 내보내지 않는다', () => {
  const r = parseRecord('{"pane":"%1","ts":1,"tmuxSession":"일감","hook":{}}');
  assert.equal(r.displayName, '일감');
});

test('**지금 묻고 있는 페인은 빼고 센다** — 카드가 이미 보여 주고 있다', () => {
  const records = [at(Date.now()), { ...at(Date.now()), pane: '%2' }];
  assert.deepEqual(missed(records, new Set(['%1'])).map((r) => r.pane), ['%2']);
});

test('**어제 일은 버린다** — 오늘 알려도 할 수 있는 것이 없다', () => {
  const now = Date.now();
  const old = at(now - MAX_AGE_MS - 1);
  const fresh = at(now - 1000);
  assert.equal(missed([old], new Set(), now).length, 0);
  assert.equal(missed([fresh], new Set(), now).length, 1);
});

test('최근 것이 앞', () => {
  const now = Date.now();
  const list = [
    { ...at(now - 3000), pane: '%a' },
    { ...at(now - 1000), pane: '%c' },
    { ...at(now - 2000), pane: '%b' },
  ];
  assert.deepEqual(missed(list, new Set(), now).map((r) => r.pane), ['%c', '%b', '%a']);
});

test('**안내로 띄우는 것은 승인 대기뿐이다** — 유휴까지 세면 숫자가 부풀어 결재 건이 묻힌다', () => {
  const now = Date.now();
  const list = [at(now), { ...at(now), pane: '%2', kind: 'idle' }, { ...at(now), pane: '%3', kind: null }];
  assert.equal(list.length, 3);
  assert.equal(blocking(list).length, 1);
});

test('한 줄 안내 — 0건이면 말하지 않는다', () => {
  assert.equal(summary(0), null);
  assert.equal(summary(-1), null);
  assert.equal(summary(2), '자리를 비운 사이 승인 2건이 멈춰 있었습니다');
});

test('살아 있는 페인 목록을 배열로 줘도 된다 — 부르는 쪽이 Set 을 만들 필요는 없다', () => {
  assert.equal(missed([at(Date.now())], ['%1']).length, 0);
  assert.equal(missed([at(Date.now())], null).length, 1);
});
