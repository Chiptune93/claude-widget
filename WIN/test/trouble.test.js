import { test } from 'node:test';
import assert from 'node:assert/strict';

import { troubleCause, troubleKind, troubleNotice, BACKEND_TITLE } from '../src/trouble.js';

test('아예 없는 것과 대답 없는 것을 가른다 — 할 일이 다르다', () => {
  assert.equal(troubleKind('spawn wsl.exe ENOENT'), 'missing');
  assert.equal(troubleKind('Windows Subsystem for Linux has no installed distributions.'), 'missing');
  assert.equal(troubleKind('설치된 배포가 없습니다.'), 'missing');
  assert.equal(troubleKind('no server running on /tmp/tmux-0/default'), 'unreachable');
  assert.equal(troubleKind('bash: tmux: command not found'), 'missing');
});

test('갈래를 모르면 «붙지 못했습니다» 로 둔다 — 설치하라고 잘못 시키지 않는다', () => {
  assert.equal(troubleKind(''), 'unreachable');
  assert.equal(troubleKind(null), 'unreachable');
  assert.equal(troubleKind(undefined), 'unreachable');
});

test('제목은 **무엇이** 안 되는지를 말한다 — 백엔드 이름이 들어간다', () => {
  assert.ok(troubleNotice('ENOENT').title.startsWith(BACKEND_TITLE));
  assert.ok(troubleNotice('no server running').title.startsWith(BACKEND_TITLE));
});

test('갈래마다 다른 제목 — 「찾지 못했습니다」 와 「붙지 못했습니다」', () => {
  assert.match(troubleNotice('spawn wsl.exe ENOENT').title, /찾지 못했습니다$/);
  assert.match(troubleNotice('no server running').title, /붙지 못했습니다$/);
});

test('**고칠 방법을 말한다** — 「없습니다」 만으로는 할 수 있는 일이 없다', () => {
  assert.match(troubleNotice('spawn wsl.exe ENOENT').detail, /WSL 을 깔고/);
  assert.match(troubleNotice('no server running').detail, /tmux 를 먼저 실행/);
});

test('원문 오류도 남긴다 — 윈도우는 길이 하나뿐이라 그게 유일한 단서다', () => {
  assert.match(troubleNotice('no server running on /tmp/tmux-0/default').detail,
    /no server running on \/tmp\/tmux-0\/default/);
});

test('원문이 없으면 빈 줄을 덧붙이지 않는다', () => {
  const notice = troubleNotice('');
  assert.ok(!notice.detail.endsWith('\n'));
  assert.ok(!notice.detail.includes('\n'));
});

test('멀쩡한 것을 판정하지 않는다 — 부르는 쪽이 못 붙었을 때만 부른다', () => {
  // 안내는 **언제나** 만들어진다. 「멀쩡하면 null」 은 부르는 쪽(main.js)의 몫이고,
  // 이 함수는 갈래를 모를 때도 말이 되는 문장을 내놓아야 한다.
  assert.ok(troubleNotice(null).title);
  assert.ok(troubleNotice(null).detail);
});

test('원인을 한 단계 더 가른다 — 원문 오류로', () => {
  assert.equal(troubleCause('error connecting to /tmp/tmux-1000/default (No such file or directory)'), 'no-server');
  assert.equal(troubleCause('no server running on /tmp/tmux-0/default'), 'no-server');
  assert.equal(troubleCause('spawn wsl.exe ENOENT'), 'no-wsl');
  assert.equal(troubleCause('Windows Subsystem for Linux has no installed distributions.'), 'no-distro');
  assert.equal(troubleCause('There is no distribution with the supplied name.\nError code: Wsl/Service/WSL_E_DISTRO_NOT_FOUND'), 'no-distro');
  assert.equal(troubleCause('execvpe(tmux) failed: No such file or directory'), 'no-tmux');
  assert.equal(troubleCause('bash: tmux: command not found'), 'no-tmux');
  assert.equal(troubleCause('시간 제한을 넘겼습니다'), 'unknown');
});

test('tmux 는 있는데 세션이 없다 — 설치하라고 하지 않고 먼저 띄우라고 한다 (실측 2026-09-30)', () => {
  const notice = troubleNotice('error connecting to /tmp/tmux-1000/default (No such file or directory)');
  assert.match(notice.title, /붙지 못했습니다$/);
  assert.match(notice.detail, /tmux 는 있지만 떠 있는 세션이 없습니다/);
  assert.match(notice.detail, /그 안에서 claude 를 실행/);
  assert.doesNotMatch(notice.detail, /깔고/);
});

test('어느 배포판을 봤는지 말한다 — 비어 있으면 기본 배포판', () => {
  assert.match(troubleNotice('no server running').detail, /WSL 기본 배포판/);
  assert.match(troubleNotice('no server running', { distro: 'Ubuntu' }).detail, /배포판 'Ubuntu'/);
  assert.match(troubleNotice('execvpe(tmux) failed').detail, /비어 있으면 WSL 기본 배포판을 봅니다/);
  assert.doesNotMatch(troubleNotice('execvpe(tmux) failed', { distro: 'Ubuntu' }).detail, /비어 있으면/);
});

test('배포판이 없으면 설정에서 고르라고 한다', () => {
  const notice = troubleNotice('WSL_E_DISTRO_NOT_FOUND', { distro: 'Ubuntu-22.04' });
  assert.match(notice.title, /찾지 못했습니다$/);
  assert.match(notice.detail, /배포판 'Ubuntu-22.04' 를 찾지 못했습니다/);
});
