import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { parsePrompt, isSameQuestion, keystrokesToSelect, cancelKeystrokes } from '../src/prompt-parse.js';

const here = dirname(fileURLToPath(import.meta.url));
/** 픽스처는 **실물이다** — 맥 판과 같은 화면을 쓴다. 읽는 대상이 같으니 규칙도 같아야 한다. */
const fixture = (name) => readFileSync(join(here, 'fixtures', `${name}.txt`), 'utf8');

test('Bash 승인 — 질문과 선택지를 뽑는다', () => {
  const p = parsePrompt(fixture('permission-prompt'));
  assert.equal(p.title, 'Bash command');
  assert.equal(p.question, 'Do you want to proceed?');
  assert.equal(p.options.length, 4);
  assert.equal(p.options[0].label, 'Yes');
  assert.equal(p.options[0].isSelected, true);
  assert.equal(p.options[3].label, 'No');
  assert.ok(p.options[1].label.startsWith('Yes, and allow access to /tmp'));
  assert.ok(p.body.includes('touch /tmp/scratch-ask-sample-target.txt'));
  assert.ok(!p.body.includes('Tip: auto mode'));
  assert.ok(p.canCancel);
});

test('MCP 도구 — 설명서는 본문에서 뺀다', () => {
  const p = parsePrompt(fixture('mcp-tool-prompt'));
  assert.equal(p.title, 'Tool use');
  assert.deepEqual(p.options.map((o) => o.number), [1, 2]);
  assert.ok(p.body.includes('demo-build-svc'));
  assert.ok(!p.body.includes('About the'));
  assert.ok(p.hiddenLineCount > 0);
});

test('파일 쓰기 승인 — 질문은 한 줄, 구분선은 안 섞인다', () => {
  const p = parsePrompt(fixture('write-permission'));
  assert.equal(p.question, 'Do you want to create loop2-write-target.txt?');
  assert.ok(!p.question.includes('─') && !p.question.includes('╌'));
  assert.equal(p.title, 'Create file');
  assert.ok(p.body.includes('loop2-write-target.txt'));
  assert.ok(p.body.includes('hello'));
  assert.ok(!p.body.includes('╌'));
  assert.ok(p.options[1].label.includes('shift+tab'));
});

test('잘린 화면 — 제목을 지어내지 않는다', () => {
  const p = parsePrompt(fixture('truncated-narrow'));
  assert.equal(p.title, '');
  assert.ok(!p.body.includes('switch to auto mode'));
  assert.equal(p.question, 'Do you want to proceed?');
  assert.ok(p.body.includes('touch /tmp/loopB-tiny.txt'));
  assert.deepEqual(p.options.map((o) => o.number), [1, 2, 3, 4]);
});

test('질문 폼 — 거터·탭 바·구분선을 걷어낸다', () => {
  const p = parsePrompt(fixture('question-form'));
  assert.ok(!p.question.startsWith('│'));
  assert.ok(p.question.includes('어디로 보낼까요?'));
  assert.ok(!p.title.includes('Submit') && !p.title.includes('☐'));
  for (const o of p.options) assert.ok(!o.label.includes('─'), `${o.number}번에 구분선`);
  assert.deepEqual(p.options.map((o) => o.number), [1, 2, 3, 4, 5]);
});

test('에이전트가 쓴 번호 목록은 프롬프트가 아니다', () => {
  assert.equal(parsePrompt(fixture('false-positive-prose')), null);
});

test('커서가 없으면 프롬프트가 아니다', () => {
  const screen = ['─'.repeat(30), ' Bash command', '', ' Do you want to proceed?',
    '   1. Yes', '   2. No', '', ' Esc to cancel'].join('\n');
  assert.equal(parsePrompt(screen), null);
});

test('커서가 있어도 두 번째 표식이 없으면 아니다', () => {
  assert.equal(parsePrompt('골라 주세요\n ❯ 1. 예\n   2. 아니오'), null);
});

test('같은 물음인지 — 커서만 옮긴 것은 같다', () => {
  const make = (q, labels, sel) => ({
    question: q,
    options: labels.map((l, i) => ({ number: i + 1, label: l, isSelected: i + 1 === sel })),
  });
  assert.ok(isSameQuestion(make('proceed?', ['Yes', 'No'], 1), make('proceed?', ['Yes', 'No'], 2)));
  assert.ok(!isSameQuestion(make('proceed?', ['Yes', 'No'], 1), make('create?', ['Yes', 'No'], 1)));
  assert.ok(!isSameQuestion(make('proceed?', ['Yes', 'No'], 1), make('proceed?', ['Yes', 'Allow', 'No'], 1)));
});

test('선택 키 — 9 이하는 숫자, 10 이상은 커서 이동', () => {
  assert.deepEqual(keystrokesToSelect(3, 1), ['3']);
  assert.deepEqual(keystrokesToSelect(12, 10), ['Down', 'Down', 'Enter']);
  assert.deepEqual(keystrokesToSelect(10, 12), ['Up', 'Up', 'Enter']);
  assert.deepEqual(keystrokesToSelect(10, 10), ['Enter']);
  assert.equal(keystrokesToSelect(0, 1), null);
  assert.deepEqual(cancelKeystrokes(), ['Escape']);
});

test('번호 없는 선택지 — 신뢰 확인 창', () => {
  const p = parsePrompt(fixture('trust-dialog'));
  assert.equal(p.options.length, 2);
  assert.equal(p.options[0].label, 'No, exit');
  assert.equal(p.options[0].isSelected, true);
  assert.equal(p.options[1].label, 'Yes, I trust this folder');
  assert.equal(p.isNumbered, false);
});

test('번호 없는 것은 커서로 고른다 — 숫자는 안 먹는다', () => {
  assert.deepEqual(keystrokesToSelect(2, 1, false), ['Down', 'Enter']);
  assert.deepEqual(keystrokesToSelect(1, 2, false), ['Up', 'Enter']);
  assert.deepEqual(keystrokesToSelect(2, 1, true), ['2']);
});

test('프롬프트를 «인용한» 화면은 프롬프트가 아니다', () => {
  // 커서·형제·바닥글이 실물과 같은 간격으로 들어맞아도, 그 뒤에 설명이 이어지면 아니다.
  assert.equal(parsePrompt(fixture('false-positive-quoted')), null);
});

test('기존 프롬프트는 여전히 번호 있는 것으로 읽힌다', () => {
  for (const name of ['permission-prompt', 'mcp-tool-prompt', 'write-permission', 'question-form']) {
    assert.equal(parsePrompt(fixture(name)).isNumbered, true, name);
  }
});
