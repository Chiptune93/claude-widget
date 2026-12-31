/**
 * 창 뒤의 절차 — 한 바퀴 훑기와 답 보내기.
 *
 * **Electron 없이 돈다.** `run` 을 넘겨 받게 만든 덕에, 창을 띄우지 않고도
 * 「무엇을 띄울 것인가」 와 「언제 보내지 않는가」 가 전부 덮인다.
 * 이 저장소에서 「될 것이다」 는 근거가 아니다.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { scanOnce } from '../app/scan.js';
import { answerRequest, cancelRequest } from '../app/answer.js';

const fixture = (name) =>
  readFileSync(fileURLToPath(new URL(`./fixtures/${name}`, import.meta.url)), 'utf8');

const PANE_LINE = 'work\t%3\tclaude\t/home/user/프로젝트';
const ok = (out) => ({ ok: true, out, err: '' });
const fail = (err) => ({ ok: false, out: '', err });

/** 마커는 실행마다 달라지므로, 넘어온 인자에서 되읽어 화면을 만들어 준다. */
function capturingRunner({ panes = PANE_LINE, screen, batch = true, onSend }) {
  const calls = [];
  const run = (invocation) => {
    calls.push(invocation);
    const args = invocation.arguments;
    if (args.includes('list-panes')) return panes === null ? fail('no server running') : ok(panes);
    if (args.includes('display-message') && args.includes('capture-pane')) {
      if (!batch) return fail('batch 안 됨');
      const token = args.find((a) => typeof a === 'string' && a.includes('#{pane_id}'));
      const marker = token.slice(0, token.indexOf('#{pane_id}'));
      return ok(`${marker}%3${marker}\n${screen}`);
    }
    if (args.includes('capture-pane')) return ok(screen);
    if (args.includes('send-keys')) { onSend?.(args); return ok(''); }
    return ok('');
  };
  return { run, calls };
}

// ── 한 바퀴 훑기 ─────────────────────────────────────────────────────────────

test('페인 목록을 못 읽으면 «못 붙었다» 로 돌려준다 — 빈 관측이 아니다', async () => {
  const { run } = capturingRunner({ panes: null, screen: '' });
  const result = await scanOnce(run, '');
  assert.equal(result.reachable, false);
  // 빈 관측으로 처리하면 답해야 할 카드가 화면에서 사라진다.
  assert.deepEqual(result.requests, []);
  assert.match(result.error, /no server running/);
});

test('페인이 하나도 없으면 붙기는 했다 — 없는 것과 못 본 것은 다르다', async () => {
  const { run } = capturingRunner({ panes: '', screen: '' });
  const result = await scanOnce(run, '');
  assert.equal(result.reachable, true);
  assert.deepEqual(result.requests, []);
});

test('실물 화면에서 프롬프트를 뽑는다 (묶어 뜨기 경로)', async () => {
  const { run } = capturingRunner({ screen: fixture('permission-prompt.txt') });
  const result = await scanOnce(run, '');
  assert.equal(result.requests.length, 1);
  assert.equal(result.requests[0].pane.id, '%3');
  assert.equal(result.requests[0].backend, 'wsl');
  assert.ok(result.requests[0].prompt.question.length);
});

test('묶어 뜨기가 실패하면 하나씩 간다 — 그 바퀴를 통째로 버리지 않는다', async () => {
  const { run, calls } = capturingRunner({ screen: fixture('permission-prompt.txt'), batch: false });
  const result = await scanOnce(run, '');
  assert.equal(result.requests.length, 1);
  // 묶어 뜨기 한 번 + 낱장 한 번이 모두 불렸다.
  assert.equal(calls.filter((c) => c.arguments.includes('display-message')).length, 1);
});

test('마커는 실행마다 새로 만든다 — 고정하면 그 글자가 화면에 있을 때 경계를 잘못 잡는다', async () => {
  const { run, calls } = capturingRunner({ screen: fixture('permission-prompt.txt') });
  await scanOnce(run, '');
  await scanOnce(run, '');
  const markers = calls
    .filter((c) => c.arguments.includes('display-message'))
    .map((c) => c.arguments.find((a) => typeof a === 'string' && a.includes('#{pane_id}')));
  assert.equal(markers.length, 2);
  assert.notEqual(markers[0], markers[1]);
});

test('산문의 번호 목록은 카드가 되지 않는다 — 오탐 0건도 결과다', async () => {
  const { run } = capturingRunner({ screen: fixture('false-positive-prose.txt') });
  assert.deepEqual((await scanOnce(run, '')).requests, []);
});

test('배포판을 지정하면 모든 호출에 실린다', async () => {
  const { run, calls } = capturingRunner({ screen: fixture('permission-prompt.txt') });
  await scanOnce(run, 'Ubuntu');
  assert.ok(calls.every((c) => c.arguments.slice(0, 2).join(' ') === '-d Ubuntu'));
});

// ── 답 보내기 ────────────────────────────────────────────────────────────────

const requestFrom = async (screenName) => {
  const { run } = capturingRunner({ screen: fixture(screenName) });
  return (await scanOnce(run, '')).requests[0];
};

test('같은 물음이면 보낸다', async () => {
  const request = await requestFrom('permission-prompt.txt');
  const sent = [];
  const { run } = capturingRunner({
    screen: fixture('permission-prompt.txt'),
    onSend: (args) => sent.push(args),
  });
  const result = await answerRequest({ run, distro: '', request, target: 2 });
  assert.equal(result.sent, true);
  assert.equal(sent.length, 1);
  assert.ok(sent[0].includes('2'));
});

test('**화면이 바뀌었으면 보내지 않는다** — 사용자가 터미널에서 먼저 답했을 수 있다', async () => {
  const request = await requestFrom('permission-prompt.txt');
  const sent = [];
  // 카드가 뜬 뒤 화면이 다른 프롬프트로 바뀐 상황.
  const { run } = capturingRunner({
    screen: fixture('question-form.txt'),
    onSend: (args) => sent.push(args),
  });
  const result = await answerRequest({ run, distro: '', request, target: 2 });
  assert.deepEqual(result, { sent: false, reason: 'changed' });
  // 한 글자도 나가지 않았다 — 보지도 않은 것을 승인하는 사고를 막는 자리다.
  assert.equal(sent.length, 0);
});

test('화면을 못 읽으면 보내지 않는다', async () => {
  const request = await requestFrom('permission-prompt.txt');
  const run = () => fail('lost server');
  assert.deepEqual(
    await answerRequest({ run, distro: '', request, target: 1 }),
    { sent: false, reason: 'unreadable' });
});

test('빈 글자는 보내지 않는다 — 되돌릴 방법이 없다', async () => {
  const request = await requestFrom('question-form.txt');
  const sent = [];
  const { run } = capturingRunner({
    screen: fixture('question-form.txt'),
    onSend: (args) => sent.push(args),
  });
  const result = await answerRequest({ run, distro: '', request, target: 4, text: '   ' });
  assert.deepEqual(result, { sent: false, reason: 'no-keys' });
  assert.equal(sent.length, 0);
});

test('글자가 섞이면 단계가 나뉘고, 그 사이를 쉰다', async () => {
  const request = await requestFrom('question-form.txt');
  const pauses = [];
  const { run } = capturingRunner({ screen: fixture('question-form.txt') });
  const result = await answerRequest({
    run, distro: '', request, target: 4, text: 'Enter',
    sleep: async (ms) => { pauses.push(ms); },
  });
  assert.equal(result.sent, true);
  // 한 호출로 보내면 claude 가 셋을 같은 화면 상태로 처리해 친 글자가 버려진다.
  assert.ok(result.steps > 1, '단계가 나뉘어야 한다');
  assert.equal(pauses.length, result.steps - 1);
  assert.ok(pauses.every((ms) => ms === 400));
});

test('친 글자는 `-l` 로 나간다 — 「Enter」 가 키로 해석되면 안 된다', async () => {
  const request = await requestFrom('question-form.txt');
  const sent = [];
  const { run } = capturingRunner({
    screen: fixture('question-form.txt'),
    onSend: (args) => sent.push(args),
  });
  // 쉬는 시간은 위에서 덮었다. 여기서 진짜로 기다리면 테스트만 느려진다.
  await answerRequest({ run, distro: '', request, target: 4, text: 'Enter', sleep: async () => {} });
  const literal = sent.find((args) => args.includes('-l'));
  assert.ok(literal, '`-l` 구간이 있어야 한다');
  assert.equal(literal[literal.indexOf('-l') + 1], 'Enter');
});

test('물러나기는 Escape 한 번이다', async () => {
  const request = await requestFrom('permission-prompt.txt');
  const sent = [];
  const { run } = capturingRunner({
    screen: fixture('permission-prompt.txt'),
    onSend: (args) => sent.push(args),
  });
  await cancelRequest({ run, distro: '', request });
  assert.equal(sent.length, 1);
  assert.ok(sent[0].includes('Escape'));
});

test('다른 본문으로 바뀐 동일 질문은 전송하지 않는다', async () => {
  const request = await requestFrom('permission-prompt.txt');
  const altered = { ...request, prompt: { ...request.prompt, body: `${request.prompt.body}\n다른 명령` } };
  const { run, calls } = capturingRunner({ screen: fixture('permission-prompt.txt') });
  assert.deepEqual(await answerRequest({ run, distro: '', request: altered, target: 1 }),
    { sent: false, reason: 'changed' });
  assert.equal(calls.filter((c) => c.arguments.includes('send-keys')).length, 0);
});

test('없는 선택지와 일반 선택지의 자유입력은 보내지 않는다', async () => {
  const request = await requestFrom('question-form.txt');
  const { run, calls } = capturingRunner({ screen: fixture('question-form.txt') });
  assert.equal((await answerRequest({ run, distro: '', request, target: 99 })).reason, 'invalid-target');
  assert.equal((await answerRequest({ run, distro: '', request, target: 1, text: '비밀' })).reason, 'invalid-target');
  assert.equal(calls.filter((c) => c.arguments.includes('send-keys')).length, 0);
});

test('키 전송 실패는 즉시 멈추고 성공으로 기록하지 않는다', async () => {
  const request = await requestFrom('question-form.txt');
  let sends = 0;
  const { run } = capturingRunner({ screen: fixture('question-form.txt') });
  const failing = (invocation) => {
    if (invocation.arguments.includes('send-keys')) {
      sends += 1;
      return fail('pane disappeared');
    }
    return run(invocation);
  };
  const result = await answerRequest({
    run: failing, distro: '', request, target: 4, text: '내용', sleep: async () => {},
  });
  assert.equal(result.sent, false);
  assert.equal(result.reason, 'failed');
  assert.equal(result.steps, 0);
  assert.equal(sends, 1);
});

test('취소 직전 화면 변경 또는 전송 실패면 취소 성공으로 말하지 않는다', async () => {
  const request = await requestFrom('permission-prompt.txt');
  const changed = capturingRunner({ screen: fixture('question-form.txt') });
  assert.deepEqual(await cancelRequest({ run: changed.run, distro: '', request }),
    { cancelled: false, reason: 'changed' });
  assert.equal(changed.calls.filter((c) => c.arguments.includes('send-keys')).length, 0);
  const same = capturingRunner({ screen: fixture('permission-prompt.txt') });
  const failing = (invocation) => invocation.arguments.includes('send-keys')
    ? fail('pane disappeared') : same.run(invocation);
  assert.equal((await cancelRequest({ run: failing, distro: '', request })).reason, 'failed');
});

test('낱장 캡처 실패 페인은 질문 없음과 구분한다', async () => {
  const run = (invocation) => {
    const args = invocation.arguments;
    if (args.includes('list-panes')) return ok(PANE_LINE);
    return fail('capture unavailable');
  };
  const result = await scanOnce(run, '');
  assert.equal(result.reachable, true);
  assert.deepEqual(result.failedPaneIds, ['%3']);
  assert.deepEqual(result.requests, []);
});
