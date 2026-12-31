/**
 * **그 기계에서 정말 되는지 재는 도구.**
 *
 * 규칙 층은 단위 테스트로 덮여 있지만, 거기엔 «실제로 `wsl.exe` 를 띄웠을 때» 가
 * 빠져 있다 — 만든 기계가 macOS 라 한 줄도 실행해 보지 못했기 때문이다
 * (`WIN/README.md` 의 [검증된 것 / 안 된 것]).
 *
 * 이 스크립트는 그 빈칸을 **측정으로** 채운다. 읽기만 하는 단계와, 키를 실제로
 * 보내는 단계가 나뉘어 있다:
 *
 * ```
 * node tools/probe.js            # 읽기만 — 아무것도 바꾸지 않는다
 * node tools/probe.js --send     # 전용 페인을 직접 만들어 키를 보내 본다
 * ```
 *
 * **`--send` 도 남의 페인은 건드리지 않는다.** 전용 이름(`askbox-probe`)으로 자기
 * 세션을 만들고, 끝나면 치운다. 돌고 있는 claude 창에는 한 글자도 보내지 않는다.
 *
 * 의존성은 0개다. 노드 내장 모듈만 쓴다.
 */

import { spawnSync } from 'node:child_process';
import process from 'node:process';
import {
  listPanes, parsePanes, capture, captureAll, parseCaptures, sendKeys, sendSteps,
  STEP_PAUSE_MS,
} from '../src/wsl-backend.js';
import { parsePrompt, keystrokesToType } from '../src/prompt-parse.js';
import { decodeWslOutput, detectWslEncoding } from '../src/decode.js';

/**
 * **윈도우 밖에서도 돌게 한다.** 백엔드는 언제나 `wsl.exe -e tmux …` 를 만드는데,
 * WSL 안(또는 맥)에서 이 도구를 돌리면 `wsl.exe` 가 없다. 그때는 껍데기를 벗겨
 * tmux 를 직접 부른다 — 재려는 것은 같은 tmux 명령이 먹느냐이지 껍데기가 아니다.
 */
const insideWindows = process.platform === 'win32';

function run({ executable, arguments: args }) {
  const [exe, argv] = insideWindows
    ? [executable, args]
    : ['tmux', args.slice(args.indexOf('-e') + 2)];
  // 바이트로 받아 **읽는 자리에서** 가른다. `wsl.exe` 자신의 메시지는 UTF-16LE,
  // 자식(tmux)의 출력은 UTF-8 이라 하나로 정하면 반드시 한쪽이 깨진다.
  const result = spawnSync(exe, argv, { encoding: 'buffer', windowsHide: true });
  return {
    ok: result.status === 0,
    out: decodeWslOutput(result.stdout),
    err: decodeWslOutput(result.stderr).trim() || (result.error ? String(result.error) : ''),
  };
}

const checks = [];
const record = (name, ok, detail) => {
  checks.push({ name, ok, detail });
  console.log(`${ok ? '✅' : '❌'} ${name}${detail ? `  — ${detail}` : ''}`);
};

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const distro = process.argv.includes('--distro')
  ? process.argv[process.argv.indexOf('--distro') + 1]
  : null;

// ── 1. 껍데기가 있는가 ────────────────────────────────────────────────────────
if (insideWindows) {
  const wsl = spawnSync('wsl.exe', ['-l', '-q'], { encoding: 'buffer', windowsHide: true });
  // `wsl -l` 은 UTF-16LE 로 뱉는다(2026-09-22 실측). 무엇으로 읽었는지도 함께 남긴다 —
  // 다음 사람이 이 판정을 의심할 수 있어야 한다.
  const listed = decodeWslOutput(wsl.stdout).split(/\r?\n/).filter(Boolean);
  const failure = decodeWslOutput(wsl.stderr).trim();
  const encoding = detectWslEncoding(wsl.stdout.length ? wsl.stdout : wsl.stderr);
  record(
    'wsl.exe 실행',
    wsl.status === 0,
    listed.length ? `배포판 ${listed.join(' · ')} (${encoding} 로 읽음)` : `${failure} (${encoding} 로 읽음)`,
  );
} else {
  record('wsl.exe 실행', true, `이 기계는 ${process.platform} — 껍데기를 벗기고 tmux 를 직접 부른다`);
}

// ── 2. 페인 목록 ─────────────────────────────────────────────────────────────
const list = run(listPanes(distro));
const panes = parsePanes(list.out);
record('tmux list-panes', list.ok, list.ok ? `${panes.length}개` : list.err);
if (!list.ok) {
  console.log('\ntmux 를 못 부르면 나머지는 잴 수 없다. WSL 안에 tmux 가 있는지부터 본다.');
  process.exit(1);
}

// 줄 끝(CRLF)과 한글 경로가 파싱을 통과했는가 — 실패하면 조용히 페인을 잃는다.
const raw = list.out.split('\n').filter((l) => l.trim()).length;
record('목록 파싱 (CRLF·한글 경로)', raw === panes.length, `원문 ${raw}줄 → 페인 ${panes.length}개`);

// ── 3. 묶어 뜨기 ─────────────────────────────────────────────────────────────
if (panes.length) {
  const marker = '<<<askbox>>>';
  const batched = run(captureAll(distro, panes.map((p) => p.id), marker));
  const captures = parseCaptures(batched.out, marker);
  const got = Object.keys(captures).length;
  record('captureAll 마커 분리', batched.ok && got === panes.length, `${got}/${panes.length}개`);

  const single = run(capture(distro, panes[0].id));
  record('capture-pane 한 장', single.ok, `${single.out.split('\n').length}줄`);

  const prompts = Object.entries(captures)
    .map(([id, screen]) => [id, parsePrompt(screen)])
    .filter(([, prompt]) => prompt);
  record(
    '떠 있는 화면에서 프롬프트 판정',
    true,
    prompts.length
      ? prompts.map(([id, p]) => `${id}: ${p.question.slice(0, 30)}…`).join(' / ')
      : '지금 묻고 있는 것 없음 (오탐 0건 — 이것도 결과다)');
}

// ── 4. 키를 실제로 보내 본다 (--send) ────────────────────────────────────────
if (process.argv.includes('--send')) {
  const session = 'askbox-probe';
  const target = `${session}:0.0`;
  const outFile = '/tmp/askbox-probe.txt';
  // 한 줄 읽어 파일에 적고 기다리는 페인. **claude 가 없어도** 키 전달을 잴 수 있다.
  const script = `rm -f ${outFile}; read -r LINE; printf '%s' "$LINE" > ${outFile}; sleep 30`;

  run({ executable: 'wsl.exe', arguments: ['-e', 'tmux', 'kill-session', '-t', session] });
  const made = run({
    executable: 'wsl.exe',
    arguments: ['-e', 'tmux', 'new-session', '-d', '-s', session, '-x', '120', '-y', '40', 'sh', '-c', script],
  });
  record('전용 페인 생성', made.ok, made.ok ? session : made.err);

  if (made.ok) {
    await sleep(600);
    // 「Enter」 라는 **글자**를 보낸다. `-l` 이 빠지면 tmux 가 키로 해석해 파일이 빈다.
    const typed = 'Enter 라고 친 답';
    const steps = sendSteps(distro, target, keystrokesToType(typed, 1, 1, false));
    for (const [index, step] of steps.entries()) {
      if (index > 0) await sleep(STEP_PAUSE_MS);
      run(step);
    }
    await sleep(600);

    const read = run({ executable: 'wsl.exe', arguments: ['-e', 'tmux', 'display-message', '-p', '-t', target, '#{pane_dead}'] });
    const back = run({ executable: 'wsl.exe', arguments: ['-e', 'tmux', 'run-shell', `cat ${outFile}`] });
    const landed = back.out.trim();
    record('글자 그대로 전달 (-l · 단계 분할)', landed === typed, `받은 것: «${landed}»`);
    record('페인 생존', read.ok, read.out.trim() === '0' ? '살아 있음' : read.out.trim());

    run({ executable: 'wsl.exe', arguments: ['-e', 'tmux', 'kill-session', '-t', session] });
    record('전용 페인 정리', true, '지웠다');
  }
} else {
  console.log('\n키 전달은 안 쟀다 — 재려면 `--send` 를 붙인다 (전용 페인을 만들고 끝나면 치운다).');
}

const failed = checks.filter((c) => !c.ok);
console.log(`\n${checks.length - failed.length}/${checks.length} 통과`);
if (failed.length) {
  console.log('실패:', failed.map((f) => f.name).join(' · '));
  process.exit(1);
}
