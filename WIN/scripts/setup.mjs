/**
 * **받아서 한 줄로 쓰기.** 새 기계에서 처음 하는 것.
 *
 * ```powershell
 * git clone https://github.com/Chiptune93/claude-widget.git
 * cd claude-widget\WIN
 * npm run setup
 * ```
 *
 * **앱을 묶지 않는다.** Smart App Control 이 묶은 바이너리를 차단하는 것을 봤고
 * (2026-09-23, CodeIntegrity 3033·3077), 가르는 것은 서명이 아니라 **평판**이라
 * 저장소를 배포해도 받는 사람이 빌드한 결과는 여전히 「처음 보는 파일」 이다.
 * 그런데 `node_modules` 의 `electron.exe` 는 **무서명인데도 돈다** — 널리 쓰여 평판이
 * 있기 때문이다.
 *
 * 그래서 바로가기가 **`electron.exe` 에 앱 폴더를 인자로** 주게 만든다. 쓰는 사람은
 * 시작 메뉴에서 여는 여느 앱과 같고, SAC 판정은 타지 않는다.
 *
 * 되돌리기: `npm run setup -- --remove`
 */

import { shortcutMigrationScript, installationPaths } from './branding.mjs';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const ELECTRON = join(ROOT, 'node_modules', 'electron', 'dist', 'electron.exe');
const APP_DIR = ROOT;
const ICON = join(ROOT, 'build', 'icon.ico');

function main() {
const argv = process.argv.slice(2);
const has = (f) => argv.includes(f);
const distro = argv.includes('--distro') ? argv[argv.indexOf('--distro') + 1] : null;

const psq = (v) => `'${String(v).replace(/'/g, "''")}'`;
const ps = (script) => {
  const r = spawnSync('powershell.exe',
    ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', script],
    { encoding: 'utf8' });
  return { ok: r.status === 0, out: (r.stdout ?? '').trim(), err: (r.stderr ?? '').trim() };
};
const wsl = (script) => {
  const args = [...(distro ? ['-d', distro] : []), '-e', 'bash', '-lc', script];
  const r = spawnSync('wsl.exe', args, { encoding: 'buffer' });
  return { ok: r.status === 0, out: (r.stdout ?? Buffer.alloc(0)).toString('utf8').trim() };
};

const START_MENU = join(process.env.APPDATA ?? '', 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'claude-widget.lnk');
const DESKTOP = join(process.env.USERPROFILE ?? '', 'Desktop', 'claude-widget.lnk');

// ── 되돌리기 ─────────────────────────────────────────────────────────────────

if (has('--remove')) {
  for (const lnk of [START_MENU, DESKTOP]) {
    ps(`Remove-Item ${psq(lnk)} -Force -ErrorAction SilentlyContinue`);
  }
  // 로그인 항목은 **앱이 스스로 풀게 한다** — 무엇을 등록했는지 아는 것은 앱이다.
  if (existsSync(ELECTRON)) {
    spawnSync(ELECTRON, [APP_DIR, '--login-off'], { stdio: 'ignore' });
  }
  ps(`Remove-ItemProperty 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run' -Name 'electron.app.Askbox' -ErrorAction SilentlyContinue`);
  console.log('✓ 바로가기와 로그인 항목을 뺐습니다. 폴더는 그대로 둡니다.');
  console.log('  설정·기록도 그대로입니다: %APPDATA%\\Askbox');
  process.exit(0);
}

// ── 1. 이 기계에서 돌 수 있는가 ──────────────────────────────────────────────

console.log('🔍 점검');
const blocked = [];
const warn = [];

const node = Number(process.versions.node.split('.')[0]);
if (node < 20) blocked.push(`Node 20 이상이 필요합니다 (지금 v${process.versions.node})`);
else console.log(`  ✓ Node v${process.versions.node}`);

const version = wsl('echo ok');
if (!version.ok) {
  blocked.push('WSL 을 부르지 못했습니다 — 관리자 PowerShell 에서: wsl --install -d Ubuntu\n'
    + '     (설치 뒤 재부팅이 필요하고, 배포판 첫 실행에서 사용자 계정을 만듭니다)');
} else {
  console.log('  ✓ WSL');
  const tmux = wsl('command -v tmux >/dev/null && tmux -V || true');
  if (!tmux.out) blocked.push('WSL 안에 tmux 가 없습니다 — wsl -e sudo apt install -y tmux');
  else console.log(`  ✓ ${tmux.out}`);

  const claude = wsl('command -v claude >/dev/null && claude --version 2>/dev/null | head -1 || true');
  if (!claude.out) {
    // **막지는 않는다.** 위젯은 claude 없이도 뜨고, 받을 물음이 없을 뿐이다.
    warn.push('WSL 안에 claude 가 없습니다 — 받을 물음이 없습니다\n'
      + '     넣으려면: wsl -e bash -lc "npm install -g @anthropic-ai/claude-code"');
  } else console.log(`  ✓ ${claude.out}`);
}

if (blocked.length) {
  console.error('\n차단: 아래를 먼저 해결하세요');
  for (const b of blocked) console.error(`   - ${b}`);
  process.exit(2);
}
for (const w of warn) console.log(`  ⚠️  ${w}`);

// ── 2. 의존성 ────────────────────────────────────────────────────────────────

if (!existsSync(ELECTRON)) {
  console.log('\n📦 electron 을 받습니다 (처음 한 번, 100MB 남짓)');
  const r = spawnSync('npm.cmd', ['ci'], { cwd: ROOT, stdio: 'inherit' });
  if (r.status !== 0 || !existsSync(ELECTRON)) {
    console.error('❌ npm ci 가 실패했습니다');
    process.exit(1);
  }
}
console.log('  ✓ electron');

// ── 3. 아이콘 ────────────────────────────────────────────────────────────────

/**
 * **받은 사람에게는 `build/` 가 없다.** 생성 산출물이라 `.gitignore` 에 있고,
 * 그래서 clone 에 안 들어온다. 바로가기가 `icon.ico` 를 가리키는데 그 파일이 없으면
 * **아이콘이 빈 바로가기**가 생긴다 — 이 기계에서 안 드러난 것은 `npm start` 를
 * 먼저 돌려 이미 만들어져 있었기 때문이다(2026-09-23).
 */
{
  const r = spawnSync(process.execPath, [join(ROOT, 'scripts', 'make-icon.mjs')],
    { cwd: ROOT, encoding: 'utf8' });
  if (r.status === 0 && existsSync(ICON)) console.log('  ✓ 아이콘');
  // **막지 않는다.** 아이콘이 없어도 앱은 돈다 — 바로가기가 밋밋할 뿐이다.
  else console.log('  ⚠️  아이콘을 못 만들었습니다 — 바로가기가 기본 그림으로 보입니다');
}

// ── 4. 바로가기 ──────────────────────────────────────────────────────────────

// **`electron.exe` 를 가리킨다.** 묶은 바이너리가 아니라서 SAC 판정을 타지 않는다.
const shortcut = (lnk) => ps(
  `$s=(New-Object -ComObject WScript.Shell).CreateShortcut(${psq(lnk)});`
  + `$s.TargetPath=${psq(ELECTRON)};`
  + `$s.Arguments=${psq(APP_DIR)};`
  + `$s.WorkingDirectory=${psq(ROOT)};`
  + `$s.IconLocation=${psq(ICON)};`
  + `$s.Description='터미널이 묻는 것을 데스크톱에서 답한다';$s.Save()`);

console.log('\n🔗 바로가기');
for (const [name, lnk] of [['시작 메뉴', START_MENU], ['바탕화면', DESKTOP]]) {
  const saved = shortcut(lnk);
  console.log(saved.ok ? `  ✓ ${name}` : `  ⚠️  ${name} — 못 만들었습니다`);
  if (saved.ok) ps(shortcutMigrationScript(join(dirname(lnk), 'Askbox.lnk'), lnk, [ELECTRON, installationPaths(process.env.LOCALAPPDATA ?? '').legacyExecutable]));
}

// ── 5. 띄우기 ────────────────────────────────────────────────────────────────

if (!has('--no-launch')) {
  ps(`Start-Process ${psq(ELECTRON)} -ArgumentList ${psq(APP_DIR)} -WorkingDirectory ${psq(ROOT)}`);
  console.log('\n🚀 띄웠습니다');
}

console.log(`
다음에 할 만한 것:
  · 트레이 아이콘이 «^» 숨김 영역에 들어갑니다 — 한 번 끌어내면 늘 보입니다
  · 마스코트를 우클릭 → 설정에서 «로그인 시 자동 실행» 을 켤 수 있습니다
  · 자리를 비운 사이 지나간 것까지 받으려면: node scripts/install-hook.mjs
    (WSL 안의 ~/.claude/settings.json 을 고칩니다 — 직접 묻고 백업합니다)

  되돌리기: npm run setup -- --remove
`);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
