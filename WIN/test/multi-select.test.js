/**
 * **여러 개를 고르는 문항**(AskUserQuestion 의 multiSelect).
 *
 * 픽스처는 실제로 뜬 화면이다(2026-09-30 · claude 2.1.285). 키 순서도 그 화면에 직접
 * 보내 잰 것이다 — 번호 키는 체크만 토글하고, 커서가 넘어가기 줄에 있으면 먹지 않으며,
 * 번호 여러 개를 한 호출로 보내면 토글이 통째로 사라졌다.
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { parsePrompt, isSameQuestion, keystrokesToCheck } from '../src/prompt-parse.js';
import { sendSteps } from '../src/wsl-backend.js';
import { validCheckPayload } from '../src/ipc-guard.js';
import { answerRequest } from '../app/answer.js';

const fixture = (name) =>
  readFileSync(fileURLToPath(new URL(`./fixtures/${name}`, import.meta.url)), 'utf8');
const DOWN4 = ['Down', 'Down', 'Down', 'Down'];

test('체크박스와 넘어가기 줄을 읽는다 — 라벨에는 체크 표시가 남지 않는다', () => {
  const prompt = parsePrompt(fixture('multi-select.txt'));
  assert.deepEqual(prompt.multiSelect, { advanceLabel: 'Next', cursorOnAdvance: false });
  assert.deepEqual(prompt.options.map((o) => o.isChecked), [false, false, false, false, null]);
  assert.equal(prompt.options[0].label.startsWith('사과'), true);
  assert.equal(prompt.options[3].isTextInput, true);
  // `Next` 가 마지막 선택지 라벨에 붙지 않는다.
  assert.equal(prompt.options[3].label, 'Type something');
});

test('커서가 넘어가기 줄에 있어도 프롬프트다 — 질문이 하나면 그 줄은 Submit', () => {
  const prompt = parsePrompt(fixture('multi-select-single-submit.txt'));
  assert.deepEqual(prompt.multiSelect, { advanceLabel: 'Submit', cursorOnAdvance: true });
  assert.equal(prompt.options.some((o) => o.isSelected), false);
  assert.deepEqual(prompt.options.filter((o) => o.isChecked).map((o) => o.number), [1, 3]);
});

test('체크해도 제출 단계가 아니고 몇 번째인지 지어내지 않는다', () => {
  const checked = parsePrompt(fixture('multi-select-checked.txt'));
  assert.equal(checked.form.isSubmitStage, false);
  assert.equal(checked.form.label, '2문항 폼 — 여러 개 고르기');
  const single = parsePrompt(fixture('multi-select-single-submit.txt'));
  assert.equal(single.form.isSubmitStage, false);
});

test('터미널에서 체크를 바꿔도 같은 물음이다', () => {
  const before = parsePrompt(fixture('multi-select.txt'));
  const after = parsePrompt(fixture('multi-select-checked.txt'));
  assert.equal(isSameQuestion(before, after), true);
  assert.equal(isSameQuestion(before, { ...after, question: '다른 질문' }), false);
  assert.equal(isSameQuestion(before, { ...after, multiSelect: { ...after.multiSelect, advanceLabel: 'Submit' } }), false);
});

test('달라진 것만 토글하고 넘어가기 줄까지 내려가 Enter', () => {
  const initial = parsePrompt(fixture('multi-select.txt'));
  assert.deepEqual(keystrokesToCheck(initial, [1, 3]), ['1', '3', ...DOWN4, 'Enter']);
  // 이미 1·3 이 체크된 화면에 1·3 을 원하면 토글이 없다.
  const checked = parsePrompt(fixture('multi-select-checked.txt'));
  assert.deepEqual(keystrokesToCheck(checked, [1, 3]), [...DOWN4, 'Enter']);
  assert.deepEqual(keystrokesToCheck(checked, [2]), ['1', '2', '3', ...DOWN4, 'Enter']);
  // 아무것도 안 고른 채 넘어가는 것도 claude 가 받는다 — 막지 않는다.
  assert.deepEqual(keystrokesToCheck(initial, []), [...DOWN4, 'Enter']);
});

test('커서가 넘어가기 줄에 있으면 먼저 한 칸 올린다 — 거기서는 번호 키가 먹지 않는다', () => {
  const single = parsePrompt(fixture('multi-select-single-submit.txt'));
  assert.deepEqual(keystrokesToCheck(single, [2]), ['Up', '1', '2', '3', 'Down', 'Enter']);
  assert.deepEqual(keystrokesToCheck(single, [1, 3]), ['Up', 'Down', 'Enter']);
});

test('자유 입력은 건드리지 않는다', () => {
  const initial = parsePrompt(fixture('multi-select.txt'));
  assert.deepEqual(keystrokesToCheck(initial, [4]), [...DOWN4, 'Enter']);
});

test('모르는 자리에서는 보내지 않는다 — 조용히 틀린 키를 보내지 않는다', () => {
  const initial = parsePrompt(fixture('multi-select.txt'));
  // 커서가 체크박스가 아닌 줄(Chat about this)에 있다.
  const onChat = { ...initial, options: initial.options.map((o) => ({ ...o, isSelected: o.number === 5 })) };
  assert.equal(keystrokesToCheck(onChat, [1]), null);
  // 번호가 10 이상이면 한 글자로 못 누른다.
  const many = {
    ...initial,
    options: Array.from({ length: 10 }, (_, i) => ({
      number: i + 1, label: `항목 ${i + 1}`, isSelected: i === 0, isTextInput: false, isChecked: false,
    })),
  };
  assert.equal(keystrokesToCheck(many, [10]), null);
  // 여러 개를 고르는 문항이 아니면 계산하지 않는다.
  assert.equal(keystrokesToCheck(parsePrompt(fixture('question-form.txt')), [1]), null);
});

test('번호는 한 단계씩 나눠 보낸다 — 한 호출로 보내면 토글이 사라졌다', () => {
  const steps = sendSteps('', '%3', ['Up', '1', '3', 'Down', 'Enter']);
  assert.equal(steps.length, 4);
  const keysOf = (step) => step.arguments.slice(step.arguments.indexOf('%3') + 1);
  assert.deepEqual(steps.map(keysOf), [['Up'], ['1'], ['3'], ['Down', 'Enter']]);
  // 번호 하나로 답하는 승인 상자는 예전처럼 한 번이다.
  assert.equal(sendSteps('', '%3', ['2']).length, 1);
});

/** 캡처하면 `screen` 을 돌려주고 보낸 키를 모은다. */
function runner(screen) {
  const sent = [];
  const run = async (invocation) => {
    const args = invocation.arguments;
    if (args.includes('capture-pane')) return { ok: true, out: screen, err: '' };
    if (args.includes('send-keys')) sent.push(args.slice(args.indexOf('-t') + 2));
    return { ok: true, out: '', err: '' };
  };
  return { run, sent };
}

const requestOf = (name) => ({ pane: { id: '%3' }, prompt: parsePrompt(fixture(name)) });

test('답하기는 보내기 직전 화면으로 키를 계산해 단계별로 보낸다', async () => {
  const { run, sent } = runner(fixture('multi-select-checked.txt'));
  // 카드는 체크 전 화면을 보여 줬지만 그사이 터미널에서 1·3 을 체크했다.
  const result = await answerRequest({
    run, distro: '', request: requestOf('multi-select.txt'), checked: [1], sleep: async () => {},
  });
  assert.deepEqual(result, { sent: true, steps: 2 });
  assert.deepEqual(sent, [['3'], [...DOWN4, 'Enter']]);
});

test('체크박스가 아닌 번호가 섞이거나 물음이 바뀌었으면 보내지 않는다', async () => {
  const { run, sent } = runner(fixture('multi-select.txt'));
  const request = requestOf('multi-select.txt');
  assert.deepEqual(await answerRequest({ run, distro: '', request, checked: [5] }),
    { sent: false, reason: 'changed' });
  const other = runner(fixture('question-form.txt'));
  assert.deepEqual(await answerRequest({ run: other.run, distro: '', request, checked: [1] }),
    { sent: false, reason: 'changed' });
  assert.equal(sent.length + other.sent.length, 0);
});

test('IPC 는 정수 번호 목록만 받는다', () => {
  const base = { id: 'wsl:%3', token: 't' };
  assert.equal(validCheckPayload({ ...base, checked: [1, 3] }), true);
  assert.equal(validCheckPayload({ ...base, checked: [] }), true);
  assert.equal(validCheckPayload({ ...base, checked: [1, 1] }), false);
  assert.equal(validCheckPayload({ ...base, checked: ['1'] }), false);
  assert.equal(validCheckPayload({ ...base, checked: [0] }), false);
  assert.equal(validCheckPayload({ ...base, checked: 1 }), false);
  assert.equal(validCheckPayload({ ...base, checked: Array.from({ length: 21 }, (_, i) => i + 1) }), false);
});

// ── 카드 ─────────────────────────────────────────────────────────────────────

const source = readFileSync(new URL('../app/renderer/renderer.js', import.meta.url), 'utf8');
class Element {
  constructor() {
    this.children = []; this.events = {}; this.style = { setProperty() {} }; this.className = '';
    this.classList = { add: (name) => { this.className += ` ${name}`; }, remove() {} };
  }
  append(...children) { this.children.push(...children); }
  replaceChildren() { this.children = []; }
  addEventListener(name, callback) { this.events[name] = callback; }
  setAttribute(name, value) { this[name] = value; }
  getBoundingClientRect() { return { height: 500 }; }
  remove() {}
  querySelector() { return null; }
}
const all = (node) => [node, ...node.children.flatMap(all)];
const flush = () => new Promise((resolve) => setImmediate(resolve));

test('카드는 체크를 화면에서만 바꾸고 「다음」 에서 한 번에 보낸다', async () => {
  const root = new Element();
  const calls = [];
  const state = { state: 'asking', behind: 0, request: {
    id: 'wsl:%3', token: 'first', place: 'test', paneId: '%3', question: '과일?',
    isNumbered: true, inFlight: false, confirming: false, multiSelect: { advanceLabel: 'Next' },
    options: [
      { number: 1, label: '사과', isSelected: true, isChecked: true },
      { number: 2, label: '바나나', isSelected: false, isChecked: false },
      { number: 3, label: 'Type something', isSelected: false, isChecked: false, isTextInput: true },
      { number: 4, label: 'Chat about this', isSelected: false, isChecked: null },
    ],
  } };
  vm.runInNewContext(source, {
    document: { getElementById: () => root, createElement: () => new Element(), addEventListener() {} },
    window: { askbox: {
      snapshot: async () => state, onState() {}, resize() {}, trayIcons() {},
      answer: async () => { throw new Error('번호 답하기로 가면 안 된다'); },
      check: async (payload) => { calls.push(payload); return { sent: true }; },
    } }, Image: class {}, setTimeout,
  });
  await flush();
  const boxes = () => all(root).filter((node) => node.role === 'checkbox');
  // 체크박스는 둘뿐 — 자유 입력은 안내 문구로, Chat about this 는 빠진다.
  assert.equal(boxes().length, 2);
  assert.deepEqual(boxes().map((node) => node['aria-checked']), ['true', 'false']);
  assert.ok(all(root).some((node) => node.textContent === '글자 입력은 터미널에서 하세요'));

  boxes()[1].events.click();
  assert.deepEqual(boxes().map((node) => node['aria-checked']), ['true', 'true']);
  assert.equal(calls.length, 0);

  const advance = all(root).find((node) => node.className?.split(' ').includes('send'));
  advance.events.click();
  await flush();
  // 화면 코드는 다른 실행 환경에서 돈다 — 객체 원형이 달라 값으로 비교한다.
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [{ id: 'wsl:%3', token: 'first', checked: [1, 2] }]);
});
