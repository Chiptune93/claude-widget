import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync, statSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { needsDependencyInstall, mergeNotificationHook, removeNotificationHook } from '../scripts/install-helpers.mjs';

const command = 'ASKBOX_SPOOL=/mnt/c/pending bash /home/user/.local/share/askbox/askbox-hook.sh';
const other = { type: 'command', command: 'echo keep' };
const old = { type: 'command', command: 'bash /old/askbox-hook.sh' };

test('잠금 파일만 바뀌어도 의존성을 다시 설치한다', () => {
  assert.equal(needsDependencyInstall({ beforeManifest: 'same', afterManifest: 'same', beforeLock: 'a', afterLock: 'b', electronExists: true }), true);
});

test('의존성이 그대로이고 Electron이 있으면 설치하지 않는다', () => {
  assert.equal(needsDependencyInstall({ beforeManifest: 'same', afterManifest: 'same', beforeLock: 'a', afterLock: 'a', electronExists: true }), false);
});

test('Askbox 명령 갱신은 같은 항목의 다른 훅을 보존한다', () => {
  const input = { hooks: { Notification: [{ matcher: '*', hooks: [other, old] }] } };
  const result = mergeNotificationHook(input, command);
  assert.deepEqual(result.hooks.Notification[0].hooks, [other, { type: 'command', command }]);
  assert.deepEqual(input.hooks.Notification[0].hooks, [other, old]);
});

test('Askbox 제거는 같은 항목의 다른 훅과 나머지 설정을 보존한다', () => {
  const input = { env: { KEEP: 'yes' }, hooks: { Notification: [{ matcher: '*', hooks: [old, other] }] } };
  const result = removeNotificationHook(input);
  assert.deepEqual(result, { env: { KEEP: 'yes' }, hooks: { Notification: [{ matcher: '*', hooks: [other] }] } });
});

test('Askbox 제거 시 빈 항목만 삭제한다', () => {
  const input = { hooks: { Notification: [{ matcher: '*', hooks: [old] }] } };
  const result = removeNotificationHook(input);
  assert.deepEqual(result, { hooks: {} });
});

test('여러 곳에 중복 등록된 Askbox 명령도 하나로 합친다', () => {
  const input = { hooks: { Notification: [
    { matcher: '*', hooks: [old, other] },
    { matcher: '*', hooks: [old] },
  ] } };
  const result = mergeNotificationHook(input, command);
  assert.deepEqual(result.hooks.Notification, [{ matcher: '*', hooks: [other, { type: 'command', command }] }]);
});

test('설치 진입점은 import 만으로 실행되지 않는다', () => {
  for (const name of ['setup.mjs', 'update.mjs', 'install-hook.mjs']) {
    const result = spawnSync(process.execPath, ['-e', `import('./scripts/${name}')`],
      { cwd: new URL('..', import.meta.url), encoding: 'utf8' });
    assert.equal(result.status, 0, `${name}: ${result.stderr}`);
    assert.equal(result.stdout, '', name);
  }
});

test('두 플랫폼 훅은 읽을 수 있는 기록을 개인 권한으로 교체한다', { skip: process.platform === 'win32' }, () => {
  for (const platform of ['MACs', 'WIN']) {
    const spool = mkdtempSync(join(tmpdir(), 'askbox-hook-test-'));
    const result = spawnSync('bash', [`../../${platform}/hook/askbox-hook.sh`], {
      cwd: new URL('.', import.meta.url),
      input: JSON.stringify({ cwd: '/work', message: 'waiting', notification_type: 'permission_prompt' }),
      env: { ...process.env, ASKBOX_SPOOL: spool, TMUX_PANE: '%7', WSL_DISTRO_NAME: 'Ubuntu' },
      encoding: 'utf8',
    });
    assert.equal(result.status, 0, `${platform}: ${result.stderr}`);
    const path = join(spool, platform === 'WIN' ? `${Buffer.from('Ubuntu').toString('hex')}-pane7.json` : 'pane7.json');
    const record = JSON.parse(readFileSync(path, 'utf8'));
    assert.equal(record.hook.notification_type, 'permission_prompt');
    assert.equal(result.stdout, '', '훅은 Claude에 응답을 반환하지 않는다');
    if (platform === 'WIN') assert.equal(record.distro, 'Ubuntu');
    assert.equal(statSync(path).mode & 0o077, 0, platform);
    rmSync(spool, { recursive: true, force: true });
  }
});

test('macOS 설치는 알림만 등록하고 예전 질문 훅만 제거한다', { skip: process.platform !== 'darwin' }, () => {
  const source = readFileSync(new URL('../../MACs/scripts/install.sh', import.meta.url), 'utf8');
  const match = source.match(/HOOK="\$HOOK" SETTINGS="\$SETTINGS" python3 - <<'PY'\n([\s\S]*?)\nPY\n/);
  assert.ok(match, '설치 병합 스크립트가 있어야 한다');
  const directory = mkdtempSync(join(tmpdir(), 'askbox-mac-install-'));
  try {
    const settings = join(directory, 'settings.json');
    const legacy = { type: 'command', command: '/old/askbox-bridge.sh PreToolUse' };
    const existing = { hooks: { PreToolUse: [{ matcher: '*', hooks: [other, legacy] }], PermissionRequest: [{ matcher: '*', hooks: [legacy] }] } };
    writeFileSync(settings, JSON.stringify(existing));
    const env = { ...process.env, HOOK: '/askbox/askbox-hook.sh', SETTINGS: settings };
    for (let i = 0; i < 2; i += 1) {
      const result = spawnSync('python3', ['-c', match[1]], { env, encoding: 'utf8' });
      assert.equal(result.status, 0, result.stderr);
    }
    const updated = JSON.parse(readFileSync(settings, 'utf8'));
    assert.deepEqual(updated.hooks.PreToolUse, [{ matcher: '*', hooks: [other] }]);
    assert.equal(updated.hooks.PermissionRequest, undefined);
    assert.equal(updated.hooks.Notification.length, 1);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

 test('알림 전용 설치는 기존 질문 훅을 제거하고 다른 설정을 보존한다', async () => {
  const { notificationOnlySettings } = await import('../scripts/install-helpers.mjs');
  const legacy = { type: 'command', command: '/old/askbox-bridge.sh PermissionRequest' };
  const input = { permissions: { allow: ['Read'] }, hooks: {
    PermissionRequest: [{ matcher: '*', hooks: [legacy, other] }],
    PreToolUse: [{ matcher: 'AskUserQuestion', hooks: [legacy] }],
    Notification: [{ matcher: '*', hooks: [old, other] }],
  } };
  const result = notificationOnlySettings(input, command);
  assert.deepEqual(result.hooks.PermissionRequest, [{ matcher: '*', hooks: [other] }]);
  assert.equal(result.hooks.PreToolUse, undefined);
  assert.deepEqual(result.hooks.Notification, [{ matcher: '*', hooks: [other, { type: 'command', command }] }]);
  assert.deepEqual(result.permissions, input.permissions);
  assert.deepEqual(notificationOnlySettings(result, command), result);
  assert.equal(input.hooks.PreToolUse[0].hooks.length, 1);
});
