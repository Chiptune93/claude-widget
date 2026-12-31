/**
 * **모든 화면 상태를 한 바퀴 돌며 찍는다.**
 *
 * 창을 고칠 때 「이건 되겠지」 로 넘어가면 반드시 한 상태가 깨진 채 남는다.
 * 실제로 그렇게 두 개를 놓쳤다(2026-09-23): 폼 진행이 `[object Object]` 로 뜨고
 * 있었고, 카드 구성이 맥과 달랐다. **가짜 상태로 만든 미리보기가 둘 다 가렸다** —
 * 거기선 `form` 에 문자열을 손으로 넣었기 때문이다.
 *
 * 그래서 이 도구는 **픽스처를 진짜 tmux 페인에 띄우고**, 그 화면을 `wsl.exe` 로
 * 읽어 온 결과를 찍는다. 가는 길이 실물과 같아야 실물의 버그가 드러난다.
 *
 * ```powershell
 * node tools/shots.mjs              # 전부
 * node tools/shots.mjs permission   # 이름에 그 글자가 든 것만
 * ```
 *
 * 나온 PNG 는 `shots/` 에 떨어진다(생성 산출물, 커밋하지 않는다).
 */

import { spawnSync } from 'node:child_process';
import { mkdirSync, readdirSync, rmSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const SHOTS = join(ROOT, 'shots');
const SESSION = 'askbox-shots';
const filter = process.argv[2] ?? '';

/** 픽스처를 WSL 에서 볼 수 있는 경로로. */
const wslPath = (winPath) =>
  `/mnt/${winPath[0].toLowerCase()}${winPath.slice(2).replace(/\\/g, '/')}`;

const wsl = (args) => spawnSync('wsl.exe', ['-e', 'tmux', ...args], { encoding: 'buffer' });

function show(fixture) {
  wsl(['kill-session', '-t', SESSION]);
  // 픽스처는 120×40 으로 뜬 화면이다. 페인이 작으면 위가 잘려 다른 것이 찍힌다.
  const r = wsl(['new-session', '-d', '-s', SESSION, '-x', '120', '-y', '40',
    'sh', '-c', `cat ${wslPath(fixture)}; sleep 120`]);
  return r.status === 0;
}

function capture(out) {
  // `shell: true` 를 쓰지 않는다 — 인자가 이어붙기만 하고 이스케이프되지 않는다.
  // 경로에 공백이 들어오면 그대로 갈라진다.
  const electron = join(ROOT, 'node_modules', 'electron', 'dist', 'electron.exe');
  const r = spawnSync(electron, ['.', '--capture', out], { cwd: ROOT, encoding: 'utf8' });
  return r.status === 0;
}

rmSync(SHOTS, { recursive: true, force: true });
mkdirSync(SHOTS, { recursive: true });

const fixtures = readdirSync(join(ROOT, 'test', 'fixtures'))
  .filter((f) => f.endsWith('.txt'))
  .filter((f) => !filter || f.includes(filter));

let ok = 0;
for (const name of fixtures) {
  const fixture = join(ROOT, 'test', 'fixtures', name);
  const out = join(SHOTS, name.replace('.txt', '.png'));
  process.stdout.write(`${name.padEnd(28)} `);
  if (!show(fixture)) { console.log('❌ 페인 생성 실패'); continue; }
  if (!capture(out)) { console.log('❌ 캡처 실패'); continue; }
  console.log('✅');
  ok += 1;
}

// 터미널을 아예 못 볼 때도 찍는다 — 그 화면이 제일 자주 방치된다.
wsl(['kill-server']);
process.stdout.write(`${'(말썽 — tmux 없음)'.padEnd(28)} `);
console.log(capture(join(SHOTS, 'zz-trouble.png')) ? '✅' : '❌');

console.log(`\n${ok}/${fixtures.length}  →  ${SHOTS}`);
