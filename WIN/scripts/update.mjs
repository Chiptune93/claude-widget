/**
 * **받아서 새로 고친다.** 맥 판 `make update`(= `git pull --ff-only` + `make install`)
 * 의 자리다.
 *
 * ```powershell
 * npm run update
 * ```
 *
 * 소스로 도는 앱이라 판올림은 `git pull` 이면 끝이다 — 묶을 것이 없다. 그런데
 * **그 한 줄로는 모자란 자리가 셋 있다:**
 *
 * 1. `package.json` 또는 `package-lock.json` 이 바뀌었으면 `npm ci` 를 해야 한다(안 하면 새 판이 없는
 *    모듈을 부른다).
 * 2. 아이콘 만드는 코드가 바뀌었으면 다시 그려야 한다.
 * 3. **돌고 있던 앱은 옛 코드를 쥔 채다.** 껐다 켜지 않으면 받은 것이 안 보이고,
 *    그러면 「판올림이 안 먹는다」 가 된다.
 *
 * `--ff-away` 는 맥과 같다 — **덮어쓰지 않는다.** 손댄 것이 있으면 멈추고 말한다.
 * 저장소를 쓰는 사람이 그걸 어떻게 할지는 이 스크립트가 정할 일이 아니다.
 */

import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { needsDependencyInstall } from './install-helpers.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const REPO = resolve(ROOT, '..');
const ELECTRON = join(ROOT, 'node_modules', 'electron', 'dist', 'electron.exe');

function main() {
const argv = process.argv.slice(2);
const has = (f) => argv.includes(f);

const git = (...args) =>
  spawnSync('git', ['-C', REPO, ...args], { encoding: 'utf8' });
const psq = (v) => `'${String(v).replace(/'/g, "''")}'`;
const ps = (script) => spawnSync('powershell.exe',
  ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', script],
  { encoding: 'utf8' });

/** 두 의존성 파일의 내용. pull 전후를 비교해 npm ci 가 필요한지 판정한다. */
const dependencyFile = (name) => {
  try { return readFileSync(join(ROOT, name), 'utf8'); } catch { return ''; }
};

// ── 1. 받는다 ────────────────────────────────────────────────────────────────

if (!existsSync(join(REPO, '.git'))) {
  console.error('❌ 저장소가 아닙니다 — clone 으로 받은 폴더에서 돌리세요.');
  process.exit(2);
}

const before = git('rev-parse', 'HEAD').stdout.trim();
const beforeManifest = dependencyFile('package.json');
const beforeLock = dependencyFile('package-lock.json');

console.log('⬇️  받습니다');
const pull = git('pull', '--ff-only');
if (pull.status !== 0) {
  // **덮어쓰지 않는다.** 손댄 것이 있거나 갈라졌으면 사람이 정할 일이다.
  console.error('❌ 받지 못했습니다 — 손댄 것이 있거나 갈래가 갈렸습니다.');
  console.error((pull.stderr || pull.stdout).trim());
  console.error('\n   확인: git -C .. status');
  process.exit(1);
}

const after = git('rev-parse', 'HEAD').stdout.trim();
if (before === after) {
  console.log('  ✓ 이미 최신입니다');
} else {
  const count = git('rev-list', '--count', `${before}..${after}`).stdout.trim();
  console.log(`  ✓ ${count}개 받았습니다  ${before.slice(0, 7)} → ${after.slice(0, 7)}`);
}

// ── 2. 의존성 · 아이콘 ───────────────────────────────────────────────────────

// **바뀌었을 때만 돈다.** 늘 돌리면 판올림이 느려지고, 느리면 안 하게 된다.
if (needsDependencyInstall({ beforeManifest, afterManifest: dependencyFile('package.json'),
  beforeLock, afterLock: dependencyFile('package-lock.json'), electronExists: existsSync(ELECTRON) })) {
  console.log('\n📦 의존성이 바뀌었습니다 — npm ci');
  const r = spawnSync('npm.cmd', ['ci'], { cwd: ROOT, stdio: 'inherit' });
  if (r.status !== 0) { console.error('❌ npm ci 가 실패했습니다'); process.exit(1); }
}

spawnSync(process.execPath, [join(ROOT, 'scripts', 'make-icon.mjs')], { cwd: ROOT, stdio: 'ignore' });

// ── 3. 돌고 있던 것을 다시 띄운다 ────────────────────────────────────────────

/**
 * **우리 앱만 고른다.** `electron.exe` 는 다른 앱도 쓰는 이름이라 이름만으로 죽이면
 * 남의 창을 끈다. 명령줄에 이 폴더가 들어 있는 것만 고른다.
 */
const RUNNING = `Get-CimInstance Win32_Process -Filter "Name='electron.exe'"`
  + ` | Where-Object { $_.CommandLine -like ${psq(`*${ROOT}*`)} }`;

const running = ps(`@(${RUNNING}).Count`).stdout.trim();
const wasRunning = Number(running) > 0;

if (before !== after && wasRunning) {
  if (has('--no-restart')) {
    console.log('\n⚠️  돌고 있는 claude-widget 는 **옛 코드**를 쥐고 있습니다 — 껐다 켜야 보입니다');
  } else {
    console.log('\n🔄 돌고 있던 claude-widget 를 다시 띄웁니다');
    ps(`${RUNNING} | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }`);
    ps(`Start-Process ${psq(ELECTRON)} -ArgumentList ${psq(ROOT)} -WorkingDirectory ${psq(ROOT)}`);
  }
} else if (before !== after) {
  console.log('\n   (claude-widget 가 떠 있지 않습니다 — 다음에 띄우면 새 판입니다)');
}

console.log('');
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
