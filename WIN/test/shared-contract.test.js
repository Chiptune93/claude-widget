import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { parsePrompt, isSameQuestion } from '../src/prompt-parse.js';

const root = new URL('../../', import.meta.url);
const contract = JSON.parse(readFileSync(new URL('tests/contracts/prompt-contract.json', root), 'utf8'));

test('두 플랫폼은 같은 픽스처와 기대 결과를 사용한다', () => {
  const expectedFiles = contract.cases.map(({ file }) => file).sort();
  for (const directory of ['WIN/test/fixtures/', 'MACs/Tests/AskCoreTests/Fixtures/']) {
    assert.deepEqual(readdirSync(new URL(directory, root)).sort(), expectedFiles);
  }
  for (const { file, expected } of contract.cases) {
    const win = readFileSync(new URL(`WIN/test/fixtures/${file}`, root), 'utf8');
    const mac = readFileSync(new URL(`MACs/Tests/AskCoreTests/Fixtures/${file}`, root), 'utf8');
    assert.equal(win, mac, file);
    assert.deepEqual(parsePrompt(win), expected, file);
  }
});

test('공통 승인 계약은 본문 변경을 거부하고 커서 이동만 허용한다', () => {
  for (const { file, expected } of contract.cases.filter(({ expected }) => expected)) {
    assert.equal(isSameQuestion(expected, { ...expected, body: `${expected.body}\nchanged` }), false, file);
    assert.equal(isSameQuestion(expected, {
      ...expected,
      options: expected.options.map((option) => ({ ...option, isSelected: !option.isSelected })),
    }), true, file);
  }
});

test('ASCII 커서도 공통 화면 계약과 같은 결과를 낸다', () => {
  for (const { file, expected } of contract.cases) {
    const screen = readFileSync(new URL(`WIN/test/fixtures/${file}`, root), 'utf8');
    assert.deepEqual(parsePrompt(screen.replaceAll('❯', '>')), expected, file);
  }
});

test('ASCII 입력창과 인용문을 번호 없는 선택지로 오인하지 않는다', () => {
  const screens = [
    'Question\n > typed input\n   continued input',
    'Question\n > only one line\n\n Esc to cancel',
    'Question\n > first line\n    wrong indentation\n\n Esc to cancel',
    'Question\n > quoted option\n   sibling option\n\n Esc to cancel\n > current input',
    'Question\n > 1. First\n   2. Second',
  ];
  for (const screen of screens) assert.equal(parsePrompt(screen), null, screen);
});
