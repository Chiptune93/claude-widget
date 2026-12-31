/**
 * 기록 규칙. **맥 판과 같은 파일을 읽고 쓴다** — 형식이 갈리면 두 판이 서로의 기록을
 * 못 읽는다.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
  makeEntry, entryLine, parseEntries, recent, needsTrim, trimLines,
  MAX_LINES, TRIM_SLACK, KIND_TITLES,
} from '../src/history.js';

const entry = (over = {}) => makeEntry({
  kind: 'answered', pane: '%0', place: 'work', question: 'Do you want to proceed?', ...over,
});

test('한 줄에 한 건 — 줄바꿈이 값에 섞여도 줄이 안 갈라진다', () => {
  const line = entryLine(entry({ question: '두 줄\n짜리 질문' }));
  assert.equal(line.split('\n').length, 1);
  const [back] = parseEntries(`${line}\n`);
  // 값 안의 줄바꿈은 살아 있어야 한다 — 없애 버리면 기록이 사실과 달라진다.
  assert.equal(back.question, '두 줄\n짜리 질문');
});

test('**깨진 줄은 그 줄만 버린다** — 하나 때문에 전부를 잃지 않는 것이 이 형식의 값이다', () => {
  const good = entryLine(entry({ place: 'a' }));
  const good2 = entryLine(entry({ place: 'b' }));
  const text = `${good}\n{ 여기서 잘림\n${good2}\n`;
  const back = parseEntries(text);
  assert.equal(back.length, 2);
  assert.deepEqual(back.map((e) => e.place), ['a', 'b']);
});

test('빈 줄·공백 줄은 건너뛴다', () => {
  assert.deepEqual(parseEntries('\n\n   \n'), []);
  assert.deepEqual(parseEntries(''), []);
  assert.deepEqual(parseEntries(null), []);
});

test('`at` 이 숫자가 아닌 줄은 기록으로 안 본다 — 남의 JSON 이 섞여 들어올 수 있다', () => {
  assert.deepEqual(parseEntries('{"hello":"world"}\n[1,2,3]\n"문자열"'), []);
});

test('시각은 **초 단위 숫자**다 — 맥이 secondsSince1970 으로 쓴다', () => {
  const e = entry({ at: 1_700_000_000 });
  assert.equal(JSON.parse(entryLine(e)).at, 1_700_000_000);
});

test('최근 것이 앞', () => {
  const entries = [entry({ at: 10, place: '가' }), entry({ at: 30, place: '다' }), entry({ at: 20, place: '나' })];
  assert.deepEqual(recent(entries, 2).map((e) => e.place), ['다', '나']);
});

test('보여 줄 만큼만 — 0 이나 음수면 빈 목록', () => {
  const entries = [entry({ at: 1 }), entry({ at: 2 })];
  assert.equal(recent(entries, 0).length, 0);
  assert.equal(recent(entries, -5).length, 0);
  assert.equal(recent(entries, 99).length, 2);
});

test('원본을 뒤집지 않는다 — 부르는 쪽이 들고 있던 배열이 흔들리면 안 된다', () => {
  const entries = [entry({ at: 1, place: '가' }), entry({ at: 2, place: '나' })];
  recent(entries, 2);
  assert.deepEqual(entries.map((e) => e.place), ['가', '나']);
});

test('**넘자마자 자르지 않는다** — 매번 파일을 통째로 다시 쓰게 된다', () => {
  assert.equal(needsTrim(MAX_LINES), false);
  assert.equal(needsTrim(MAX_LINES + TRIM_SLACK), false);
  assert.equal(needsTrim(MAX_LINES + TRIM_SLACK + 1), true);
});

test('자를 때는 **뒤(최근)를 남긴다**', () => {
  const lines = Array.from({ length: MAX_LINES + 500 }, (_, i) => String(i));
  const kept = trimLines(lines);
  assert.equal(kept.length, MAX_LINES);
  assert.equal(kept.at(-1), String(MAX_LINES + 499));
});

test('성격 이름은 맥과 같다 — 같은 파일을 두 판이 읽는다', () => {
  assert.deepEqual(Object.keys(KIND_TITLES), ['asked', 'answered', 'cancelled', 'failed', 'changed', 'missed', 'idle']);
  assert.equal(KIND_TITLES.answered, '답함');
  assert.equal(KIND_TITLES.cancelled, '취소');
});

test('취소에는 고른 것이 없다 — 화면이 질문을 대신 보여 주도록', () => {
  const e = makeEntry({ kind: 'cancelled', pane: '%1', place: 'work', question: '지울까요?' });
  assert.equal(e.choice, null);
});
