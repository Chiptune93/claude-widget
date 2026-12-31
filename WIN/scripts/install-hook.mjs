/**
 * Notification 훅을 **WSL 안의** Claude Code 에 등록한다.
 *
 * ```powershell
 * node scripts/install-hook.mjs            # 등록 (물어본다)
 * node scripts/install-hook.mjs --yes      # 묻지 않고
 * node scripts/install-hook.mjs --remove   # 되돌리기
 * node scripts/install-hook.mjs --distro Ubuntu
 * ```
 *
 * **왜 이 스크립트가 따로 있나.** 훅도 claude 도 `~/.claude/settings.json` 도 전부
 * **WSL 안**에 있는데, 위젯은 윈도우에 있다. 맥은 같은 파일계라 `install.sh` 한 장이면
 * 되지만 여기는 경계를 넘어야 한다.
 *
 * **파싱 도구를 WSL 에 요구하지 않는다.** 맥 판은 python3 로 settings.json 을 병합하는데,
 * 최소 배포판에는 python 도 jq 도 없을 수 있다. 그래서 **읽기·쓰기만 `wsl.exe` 에 시키고
 * 병합은 윈도우 쪽 Node 가** 한다 — 훅 스크립트가 파싱 도구를 안 쓰는 것과 같은 이유다.
 */

import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createInterface } from 'node:readline/promises';
import { removeNotificationHook, notificationOnlySettings, removeBridgeHooks } from './install-helpers.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
async function main() {
const argv = process.argv.slice(2);
const has = (flag) => argv.includes(flag);
const distro = argv.includes('--distro') ? argv[argv.indexOf('--distro') + 1] : null;
const shq = (value) => `'${String(value).replace(/'/g, `'\\''`)}'`;

/** WSL 안에서 한 줄 돌린다. 출력은 UTF-8(자식 것)이라 그대로 읽는다. */
function wsl(script, { input } = {}) {
  const args = [...(distro ? ['-d', distro] : []), '-e', 'bash', '-lc', script];
  const r = spawnSync('wsl.exe', args, { input, encoding: 'buffer' });
  return {
    ok: r.status === 0,
    out: (r.stdout ?? Buffer.alloc(0)).toString('utf8'),
    err: (r.stderr ?? Buffer.alloc(0)).toString('utf8').replace(/\0/g, '').trim(),
  };
}

const fail = (message) => { console.error(`❌ ${message}`); process.exit(1); };

// ── 1. 자리 확인 ─────────────────────────────────────────────────────────────

const probe = wsl('echo "$HOME"');
if (!probe.ok || !probe.out.trim()) fail(`WSL 을 부르지 못했습니다 — ${probe.err || '사유 없음'}`);
const home = probe.out.trim();

// 위젯이 읽는 자리. **앱과 같은 곳이어야 한다** — `app/main.js` 의 `spoolPath`.
const spoolWin = join(process.env.APPDATA ?? '', 'Askbox', 'pending');
const spoolWsl = wsl(`wslpath -u ${shq(spoolWin)}`).out.trim();
if (!spoolWsl.startsWith('/mnt/')) {
  fail(`spool 경로를 WSL 쪽으로 바꾸지 못했습니다 (${spoolWin})`);
}

const hookDir = `${home}/.local/share/askbox`;
const hookPath = `${hookDir}/askbox-hook.sh`;
const bridgePath = `${hookDir}/askbox-bridge.sh`;
const settingsPath = `${home}/.claude/settings.json`;
// **경로를 명령에 박아 넣는다.** 훅이 돌 때 환경변수가 있으리라고 믿지 않는다.
const command = `ASKBOX_SPOOL=${shq(spoolWsl)} bash ${shq(hookPath)}`;

// ── 2. 되돌리기 ──────────────────────────────────────────────────────────────

const readSettings = () => {
  const r = wsl(`if [ -e ${shq(settingsPath)} ]; then cat ${shq(settingsPath)}; else printf '{}'; fi`);
  if (!r.ok) fail(`settings.json 을 읽지 못했습니다 — ${r.err}`);
  const text = r.out.trim();
  if (!text) fail('settings.json 이 비어 있습니다. 아무것도 바꾸지 않았습니다.');
  try {
    const data = JSON.parse(text);
    if (!data || typeof data !== 'object' || Array.isArray(data)) throw new TypeError('최상위 값은 객체여야 합니다');
    return data;
  } catch (error) {
    fail(`settings.json 을 읽지 못했습니다(${error.message}). 아무것도 바꾸지 않았습니다.`);
    return null;
  }
};

const backupSettings = () => {
  const stamp = new Date().toISOString().replace(/[-:T.Z]/g, '');
  const backup = `${settingsPath}.askbox-backup-${stamp}`;
  const r = wsl(`if [ -f ${shq(settingsPath)} ]; then test ! -e ${shq(backup)} && cp ${shq(settingsPath)} ${shq(backup)} && chmod 600 ${shq(backup)}; fi`);
  if (!r.ok) fail(`settings.json 백업을 만들지 못했습니다 — ${r.err}`);
  return backup;
};

const writeSettings = (data) => {
  const body = `${JSON.stringify(data, null, 2)}\n`;
  const r = wsl(`set -e; mkdir -p ${shq(dirname(settingsPath))}; umask 077; tmp=$(mktemp ${shq(`${settingsPath}.askbox-tmp.XXXXXX`)}); trap 'rm -f "$tmp"' EXIT; cat > "$tmp"; mv -f "$tmp" ${shq(settingsPath)}`,
    { input: Buffer.from(body, 'utf8') });
  if (!r.ok) fail(`settings.json 을 쓰지 못했습니다 — ${r.err}`);
};

if (has('--remove')) {
  const data = readSettings();
  const updated = removeBridgeHooks(removeNotificationHook(data));
  if (JSON.stringify(updated) === JSON.stringify(data)) {
    console.log('↔︎ 등록돼 있지 않습니다. 그대로 둡니다.');
    process.exit(0);
  }
  const backup = backupSettings();
  writeSettings(updated);
  wsl(`rm -f ${shq(hookPath)} ${shq(bridgePath)}`);
  console.log('✓ 훅을 뺐습니다. 돌고 있는 claude 세션은 재시작해야 반영됩니다.');
  console.log(`   백업: ${backup}`);
  process.exit(0);
}

// ── 3. 묻는다 ────────────────────────────────────────────────────────────────

console.log('🪝 Notification 알림 훅을 WSL 안의 Claude Code 에 등록합니다');
console.log(`   훅 스크립트 : ${hookPath}`);
console.log(`   기록할 자리 : ${spoolWsl}`);
console.log(`   고칠 파일   : ${settingsPath}`);
console.log('   ⚠️  전역 훅이라 **모든 폴더**의 입력 대기가 이 위젯으로 모입니다');

if (!has('--yes')) {
  if (!process.stdin.isTTY) {
    console.log('   ⏭  확인을 받을 수 없어 멈춥니다 (--yes 를 주면 그대로 등록합니다)');
    process.exit(2);
  }
  const rl = createInterface({ input: process.stdin, output: process.stdout });
  const answer = (await rl.question('   진행할까요? [y/N] ')).trim().toLowerCase();
  rl.close();
  if (answer !== 'y') { console.log('   건너뜁니다'); process.exit(2); }
}

// ── 4. 훅 스크립트를 WSL 안으로 ──────────────────────────────────────────────

// **저장소 자리를 가리키지 않고 복사한다.** 묶은 앱에서는 훅이 asar 안에 있어
// bash 가 읽을 수 없고, 저장소를 옮기면 경로가 끊긴다.
const source = readFileSync(join(ROOT, 'hook', 'askbox-hook.sh'), 'utf8');
const put = wsl(`set -e; mkdir -p ${shq(hookDir)}; umask 077; tmp=$(mktemp ${shq(`${hookPath}.tmp.XXXXXX`)}); trap 'rm -f "$tmp"' EXIT; cat > "$tmp"; chmod 700 "$tmp"; mv -f "$tmp" ${shq(hookPath)}`,
  { input: Buffer.from(source.replace(/\r\n/g, '\n'), 'utf8') });
if (!put.ok) fail(`훅 스크립트를 넣지 못했습니다 — ${put.err}`);
console.log('   ✓ 훅 스크립트를 넣었습니다');

// ── 5. settings.json 병합 ────────────────────────────────────────────────────

const data = readSettings();
// **백업 먼저.** 되돌릴 수 있어야 사용자가 마음 놓고 시킨다.
const backup = backupSettings();

const already = JSON.stringify(removeNotificationHook(data)) !== JSON.stringify(data);
writeSettings(notificationOnlySettings(data, command));
console.log(already ? '   ↔︎ 이미 있어 명령만 최신으로 고쳤습니다' : '   ✓ 등록했습니다');

console.log(`   백업: ${backup}`);
console.log(`   되돌리려면: node scripts/install-hook.mjs --remove`);
console.log('   ↻ 이미 떠 있는 claude 세션은 재시작해야 훅이 걸립니다');
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main();
