/**
 * 앱을 제자리에 **복사해서** 설치한다. 맥 판 `make install` 과 같은 자리다.
 *
 * ```powershell
 * npm run app:install     # 묶고 → 복사하고 → 바로가기까지
 * node scripts/install-app.mjs --no-launch
 * ```
 *
 * **이 기계에서 개발할 때 쓰는 길이다.** 남에게 나눠 줄 설치 파일(NSIS)은 `npm run dist` 가
 * 만들고, 보통은 태그를 달면 GitHub Actions 가 만든다(2026-09-30, `WIN/README.md`).
 * 여기는 그 빌드가 함께 남기는 `dist\win-unpacked` 를 복사할 뿐이다 — 맥 `make install` 과 같은 모양.
 *
 * **다만 이것이 서명 문제를 풀지는 않는다.** 처음에는 「SAC 가 NSIS 설치본만 막고 앱은
 * 안 막으니 설치기를 없애면 된다」 고 생각했는데, **틀렸다** — 그 뒤 빌드에서 SAC 가
 * **앱 실행 파일 자체를** 막았다(2026-09-23, CodeIntegrity 이벤트 3033·3077).
 * 자세한 것은 `WIN/README.md` 의 [설치본].
 */

import { installationPaths, shortcutMigrationScript } from './branding.mjs';
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, rmSync, mkdirSync, statSync, readdirSync, copyFileSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const SOURCE = join(ROOT, 'dist', 'win-unpacked');
const paths = installationPaths(process.env.LOCALAPPDATA ?? '');
const TARGET = paths.target;
const EXE = paths.executable;

const argv = process.argv.slice(2);
const has = (f) => argv.includes(f);

/** PowerShell 한 줄. 바로가기·레지스트리는 거기서만 만들 수 있다. */
function ps(script) {
  const r = spawnSync('powershell.exe',
    ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', script],
    { encoding: 'utf8' });
  return { ok: r.status === 0, out: (r.stdout ?? '').trim(), err: (r.stderr ?? '').trim() };
}

/**
 * PowerShell **홑따옴표 리터럴**로 감싼다.
 *
 * `JSON.stringify` 를 쓰면 역슬래시가 불어나고 안에 든 따옴표가 `\"` 가 되는데,
 * PowerShell 은 그것을 다르게 읽는다 — 제거 명령을 레지스트리 값으로 넣다가 실제로
 * 깨졌다(2026-09-23). 홑따옴표 안에서는 **역슬래시가 글자 그대로**이고, 홑따옴표만
 * 두 번 써서 벗어난다. 윈도우 경로를 다루는 자리에서는 이쪽이 맞다.
 */
const psq = (value) => `'${String(value).replace(/'/g, "''")}'`;

const fail = (m) => { console.error(`❌ ${m}`); process.exit(1); };

if (!existsSync(join(SOURCE, 'claude-widget.exe'))) {
  fail(`묶은 것이 없습니다: ${SOURCE}\n   먼저 npm run dist 를 돌리세요.`);
}

// ── 1. 돌고 있으면 멈춘다 ────────────────────────────────────────────────────

// 같은 자리를 덮어쓰므로 반드시 죽여야 한다. **죽였으면 다시 띄운다** — 안 그러면
// 화면에서 위젯이 사라진 채로 끝나 「앱이 죽었나」 로 읽힌다(맥 README 가 적어 둔 것).
const ownedProcesses = `Get-Process -ErrorAction SilentlyContinue | Where-Object { @(${psq(EXE)},${psq(paths.legacyExecutable)}) -contains $_.Path }`;
const running = ps(`@(${ownedProcesses}).Count`);
if (!running.ok) fail('실행 중인 앱을 확인하지 못했습니다');
const wasRunning = Number(running.out) > 0;
if (wasRunning) {
  const stopped = ps(`${ownedProcesses} | Stop-Process -Force -ErrorAction Stop; Start-Sleep -Milliseconds 900`);
  if (!stopped.ok) fail('실행 중인 앱을 멈추지 못했습니다');
  console.log('⏹  돌고 있던 앱을 멈췄습니다');
}

// ── 2. 복사 ──────────────────────────────────────────────────────────────────

// 옛 설치본(NSIS)이 남긴 제거 프로그램은 이제 쓰지 않는다 — 있으면 치운다.
const legacy = join(TARGET, 'Uninstall Askbox.exe');
if (existsSync(legacy)) {
  rmSync(legacy, { force: true });
  console.log('🧹 옛 NSIS 제거 프로그램을 치웠습니다');
}

mkdirSync(TARGET, { recursive: true });
cpSync(SOURCE, TARGET, { recursive: true, force: true });
// 제거할 때 쓸 스크립트를 **앱 폴더 안에** 둔다 — 저장소가 없어도 지울 수 있어야 한다.
copyFileSync(join(ROOT, 'scripts', 'uninstall-app.ps1'), join(TARGET, 'uninstall.ps1'));

const size = (dir) => readdirSync(dir, { withFileTypes: true }).reduce((sum, e) => {
  const p = join(dir, e.name);
  return sum + (e.isDirectory() ? size(p) : statSync(p).size);
}, 0);
const mb = Math.round(size(TARGET) / 1024 / 1024);
console.log(`📦 복사했습니다: ${TARGET} (${mb}MB)`);

// ── 3. 바로가기 ──────────────────────────────────────────────────────────────

const shortcut = (lnk) => ps(
  `$s=(New-Object -ComObject WScript.Shell).CreateShortcut(${psq(lnk)});`
  + `$s.TargetPath=${psq(EXE)};`
  + `$s.WorkingDirectory=${psq(TARGET)};`
  + `$s.IconLocation=${psq(EXE)};`
  + `$s.Description='터미널이 묻는 것을 데스크톱에서 답한다';$s.Save()`);

const startMenu = join(process.env.APPDATA ?? '', 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'claude-widget.lnk');
const desktop = join(process.env.USERPROFILE ?? '', 'Desktop', 'claude-widget.lnk');
for (const [name, lnk] of [['시작 메뉴', startMenu], ['바탕화면', desktop]]) {
  const saved = shortcut(lnk);
  console.log(saved.ok ? `🔗 ${name} 바로가기` : `⚠️  ${name} 바로가기를 못 만들었습니다`);
  if (saved.ok) ps(shortcutMigrationScript(join(dirname(lnk), 'Askbox.lnk'), lnk, [paths.legacyExecutable]));
}

// ── 4. 「설정 › 앱」 에 보이게 ────────────────────────────────────────────────

// 설치기를 없앴다고 **지울 길까지 없애지 않는다.** 사용자가 지우러 가는 자리는
// 여기이고, 없으면 「어떻게 지우나」 가 된다.
const version = JSON.parse(
  spawnSync(process.execPath, ['-e', 'process.stdout.write(require("fs").readFileSync("package.json","utf8"))'],
    { cwd: ROOT, encoding: 'utf8' }).stdout).version;
const key = psq('HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Askbox');
const uninstallCommand = `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${join(TARGET, 'uninstall.ps1')}"`;
const reg = ps([
  `New-Item -Path ${key} -Force | Out-Null`,
  `Set-ItemProperty ${key} DisplayName 'claude-widget'`,
  `Set-ItemProperty ${key} DisplayVersion ${psq(version)}`,
  `Set-ItemProperty ${key} Publisher 'claude-widget'`,
  `Set-ItemProperty ${key} InstallLocation ${psq(TARGET)}`,
  `Set-ItemProperty ${key} DisplayIcon ${psq(EXE)}`,
  `Set-ItemProperty ${key} NoModify 1 -Type DWord`,
  `Set-ItemProperty ${key} NoRepair 1 -Type DWord`,
  `Set-ItemProperty ${key} EstimatedSize ${Math.round(size(TARGET) / 1024)} -Type DWord`,
  `Set-ItemProperty ${key} UninstallString ${psq(uninstallCommand)}`,
].join('; '));
console.log(reg.ok ? '🗂  설정 › 앱 목록에 올렸습니다' : `⚠️  목록에 못 올렸습니다: ${reg.err}`);

// 기존 자동 실행 값은 정확히 옛 설치 실행 파일을 가리킬 때만 새 경로로 옮긴다.
const runKey = psq(String.raw`HKCU:\Software\Microsoft\Windows\CurrentVersion\Run`);
const migration = ps(`$key=${runKey};foreach($name in @('Askbox','electron.app.Askbox')) {`
  + `$value=(Get-ItemProperty -LiteralPath $key -Name $name -ErrorAction SilentlyContinue).$name;`
  + `if ($value -eq ${psq('"' + paths.legacyExecutable + '"')} -or $value -eq ${psq(paths.legacyExecutable)}) {`
  + `Set-ItemProperty -LiteralPath $key -Name 'Askbox' -Value ${psq('"' + EXE + '"')};`
  + `if($name -ne 'Askbox'){Remove-ItemProperty -LiteralPath $key -Name $name}}}`);
if (!migration.ok) console.log('⚠️  자동 실행 경로를 확인하세요');
if (existsSync(paths.legacy)) console.log(`  이전 앱 폴더는 복구용으로 보존했습니다: ${paths.legacy}`);

// ── 5. 띄우기 ────────────────────────────────────────────────────────────────

if (!has('--no-launch')) {
  ps(`Start-Process ${psq(EXE)}`);
  console.log('🚀 띄웠습니다');
} else if (wasRunning) {
  // 죽여 놓고 안 띄우면 사용자는 「앱이 죽었다」 로 읽는다. 최소한 말은 한다.
  console.log('⚠️  돌고 있던 앱을 멈춘 채로 끝납니다 — 시작 메뉴에서 다시 띄우세요');
}

console.log('   트레이 아이콘이 `^` 숨김 영역에 들어갑니다 — 한 번 끌어내면 늘 보입니다');
console.log('   지우려면: 설정 › 앱, 또는 npm run app:uninstall');
