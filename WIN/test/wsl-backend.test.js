import test from 'node:test';
import assert from 'node:assert/strict';
import * as wsl from '../src/wsl-backend.js';

test('wsl.exe 를 셸 없이 부른다 — 인용부호 해석이 끼어들지 않게', () => {
  const call = wsl.listPanes();
  assert.equal(call.executable, 'wsl.exe');
  assert.deepEqual(call.arguments.slice(0, 2), ['-e', 'tmux']);
  assert.ok(call.arguments.includes('list-panes'));
});

test('페인 목록은 -u 로 UTF-8 을 강제한다 — locale 이 없으면 tmux 3.7 이 탭을 _ 로 바꾼다', () => {
  assert.deepEqual(wsl.listPanes().arguments.slice(0, 4), ['-e', 'tmux', '-u', 'list-panes']);
});

test('배포판을 지정할 수 있다', () => {
  assert.deepEqual(wsl.listPanes('Ubuntu').arguments.slice(0, 4), ['-d', 'Ubuntu', '-e', 'tmux']);
});

test('구분자는 탭 — 경로에 공백·한글이 들어간다', () => {
  const format = wsl.listPanes().arguments.at(-1);
  assert.ok(format.includes('\t'));
  assert.ok(format.includes('#{pane_current_path}'));
});

test('실측 형식의 목록을 읽는다 (CRLF 포함)', () => {
  const output = [
    'scratch-a\t%1\tclaude\t/home/user/repo one',
    'scratch-b\t%2\tnode\t/home/user/.hubs/허브/.worktrees/x-0\r',
    'wsl: 어떤 안내 메시지',
  ].join('\n');
  const panes = wsl.parsePanes(output);
  assert.equal(panes.length, 2);
  assert.equal(panes[0].displayName, 'repo one');
  assert.equal(panes[1].isWorktree, true);
});

test('모든 페인을 한 번에 — `;` 는 독립 인자여야 tmux 가 명령 구분으로 본다', () => {
  const call = wsl.captureAll(null, ['%1', '%2'], 'MK');
  assert.ok(call.arguments.includes(';'));
  assert.equal(call.arguments.filter((a) => a === 'capture-pane').length, 2);
  // `%` 를 직접 넣으면 tmux 가 먹는다 — 포맷으로 채우게 한다.
  assert.ok(call.arguments.some((a) => a.includes('#{pane_id}')));
  assert.equal(wsl.captureAll(null, [], 'MK'), null);
});

test('마커로 갈라 페인별 화면을 돌려준다', () => {
  const out = 'wsl 안내\nMK%1MK\nfirst\nsecond\nMK%2MK\nother';
  const caps = wsl.parseCaptures(out, 'MK');
  assert.equal(caps['%1'], 'first\nsecond');
  assert.equal(caps['%2'], 'other');
});

test('빈 화면도 항목으로 남는다 — 없는 것과 빈 것은 다르다', () => {
  const caps = wsl.parseCaptures('MK%1MK\nMK%2MK\nx', 'MK');
  assert.equal(caps['%1'], '');
  assert.equal(caps['%2'], 'x');
});

test('키는 한 번에 보낸다', () => {
  assert.deepEqual(
    wsl.sendKeys(null, '%7', ['Down', 'Down', 'Enter']).arguments.slice(-6),
    ['send-keys', '-t', '%7', 'Down', 'Down', 'Enter']);
});
