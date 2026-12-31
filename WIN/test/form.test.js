import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { parseFormLine, findFormProgress } from '../src/form-progress.js';
import { parsePrompt, keystrokesToType } from '../src/prompt-parse.js';
import { sendKeys, sendSteps, STEP_PAUSE_MS } from '../src/wsl-backend.js';

const here = dirname(fileURLToPath(import.meta.url));
const fixture = (name) => readFileSync(join(here, 'fixtures', `${name}.txt`), 'utf8');

/**
 * 실물 탭 바 (2026-09-22):
 * ```
 * ←  ☐ 본문 처리  ☐ 3줄 구성  ✔ Submit  →     (아직 둘 다 미답)
 * ←  ☒ 색상 테마  ☒ 폰트 크기  ✔ Submit  →     (둘 다 답함 → 제출 화면)
 *  ☐ 위젯 이름                                 (질문 하나면 화살표·Submit 없음)
 * ```
 */
test('미답·답함·제출 탭을 가른다', () => {
  const p = parseFormLine('←  ☒ 색상 테마  ☐ 폰트 크기  ✔ Submit  →');
  assert.equal(p.steps.length, 3);
  assert.equal(p.steps[0].title, '색상 테마');
  assert.equal(p.steps[0].isAnswered, true);
  assert.equal(p.steps[1].isAnswered, false);
  assert.equal(p.steps[2].isSubmit, true);
});

test('질문 수는 Submit 을 빼고 센다', () => {
  const p = parseFormLine('←  ☒ A  ☐ B  ✔ Submit  →');
  assert.equal(p.total, 2);
  assert.equal(p.answeredCount, 1);
  assert.equal(p.label, '2문항 중 2번째');
});

test('다 답했으면 제출 단계다', () => {
  const p = parseFormLine('←  ☒ A  ☒ B  ✔ Submit  →');
  assert.equal(p.isSubmitStage, true);
  assert.equal(p.label, '제출 — 2문항 답함');
});

test('질문이 하나면 굳이 «1문항 중 1번째» 라고 하지 않는다', () => {
  const p = parseFormLine(' ☐ 위젯 이름');
  assert.equal(p.total, 1);
  assert.equal(p.label, null);
});

test('탭 바가 아닌 줄은 폼이 아니다', () => {
  assert.equal(parseFormLine(' Bash command'), null);
  assert.equal(parseFormLine('Do you want to proceed?'), null);
  assert.equal(parseFormLine(''), null);
});

test('실물 화면에서 찾아낸다', () => {
  for (const [name, expected] of [['question-form', 2], ['form-submit', 2]]) {
    assert.equal(findFormProgress(fixture(name)).total, expected, name);
  }
});

test('프롬프트에 폼 진행이 함께 실린다', () => {
  assert.equal(parsePrompt(fixture('question-form')).form.label, '2문항 중 1번째');
  assert.equal(parsePrompt(fixture('form-submit')).form.isSubmitStage, true);
  // 승인 상자는 폼이 아니다.
  assert.equal(parsePrompt(fixture('permission-prompt')).form, null);
});

test('«Type something.» 은 글자를 받는 자리다', () => {
  const p = parsePrompt(fixture('question-form'));
  assert.equal(p.options.find((o) => o.isTextInput).number, 4);
  assert.equal(p.options[0].isTextInput, false);
});

/**
 * 실물 (2026-09-22): 커서를 그 줄에 올리고 글자를 치면 라벨 자리에 바로 들어간다.
 * `❯ 4. ClaudeAsk` — 그래서 **이미 친 뒤에는 자유 입력 자리인지 알 수 없다.**
 */
test('이미 글자가 들어간 뒤에는 보통 선택지로 보인다', () => {
  const p = parsePrompt(fixture('form-text-input'));
  assert.equal(p.options[3].label, 'ClaudeAsk');
  assert.equal(p.options[3].isTextInput, false);
});

test('글자를 보내는 키 묶음 — 자리로 옮기고, 치고, 확정한다', () => {
  assert.deepEqual(keystrokesToType('ClaudeAsk', 4, 1, true), ['4', { literal: 'ClaudeAsk' }, 'Enter']);
  // 번호가 없으면 커서로 옮긴다.
  assert.deepEqual(keystrokesToType('x', 3, 1, false), ['Down', 'Down', { literal: 'x' }, 'Enter']);
});

test('빈 글자는 보내지 않는다 — 실수로 빈 답이 확정된다', () => {
  assert.equal(keystrokesToType('', 4, 1, true), null);
  assert.equal(keystrokesToType('   ', 4, 1, true), null);
});

/** 글자 구간만 `-l` 로 떼어 보낸다 — 「Enter」 라고 쓴 답이 키로 나가면 안 된다. */
test('글자는 -l 로, 키는 그대로 — 한 호출 안에서 나뉜다', () => {
  const cmd = sendKeys('Ubuntu', '%3', keystrokesToType('Enter', 4, 1, true));
  assert.deepEqual(cmd.arguments, [
    '-d', 'Ubuntu', '-e', 'tmux',
    'send-keys', '-t', '%3', '4',
    ';', 'send-keys', '-t', '%3', '-l', 'Enter',
    ';', 'send-keys', '-t', '%3', 'Enter',
  ]);
});

test('글자가 없으면 예전과 똑같은 한 번의 호출이다', () => {
  assert.deepEqual(sendKeys(null, '%1', ['Down', 'Enter']).arguments,
    ['-e', 'tmux', 'send-keys', '-t', '%1', 'Down', 'Enter']);
});

/**
 * 실측 2026-09-22: `4` · 글자 · `Enter` 를 한 호출로 보내자 claude 가 셋을 같은 화면
 * 상태로 처리해, 글자는 사라지고 원래 골라져 있던 1번이 확정됐다. 그래서 나눠 보낸다.
 */
test('자리 이동 · 글자 · 확정이 세 단계로 갈린다', () => {
  const steps = sendSteps('Ubuntu', '%7', keystrokesToType('체인테스트', 4, 1, true));
  assert.equal(steps.length, 3);
  assert.deepEqual(steps[0].arguments, ['-d', 'Ubuntu', '-e', 'tmux', 'send-keys', '-t', '%7', '4']);
  assert.deepEqual(steps[1].arguments, ['-d', 'Ubuntu', '-e', 'tmux', 'send-keys', '-t', '%7', '-l', '체인테스트']);
  assert.deepEqual(steps[2].arguments, ['-d', 'Ubuntu', '-e', 'tmux', 'send-keys', '-t', '%7', 'Enter']);
  assert.ok(STEP_PAUSE_MS >= 400);
});

test('키만이면 예전처럼 한 번이다', () => {
  const steps = sendSteps(null, '%1', ['Down', 'Enter']);
  assert.equal(steps.length, 1);
  assert.deepEqual(steps[0].arguments, ['-e', 'tmux', 'send-keys', '-t', '%1', 'Down', 'Enter']);
});
