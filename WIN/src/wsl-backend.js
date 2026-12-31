/**
 * **윈도우에서 터미널을 읽고 쓰는 길 — WSL 안의 tmux.**
 *
 * 윈도우에는 «다른 프로세스의 콘솔 화면을 읽는» 공개 경로가 사실상 없다.
 * `AttachConsole` 계열은 한 프로세스가 한 콘솔에만 붙을 수 있고 ConPTY(Windows
 * Terminal)에서 무엇이 보이는지도 불확실하다. 반면 WSL 안의 tmux 는 맥에서
 * 검증한 그 경로 그대로다 — 파서·큐·안전장치를 한 줄도 바꾸지 않고 쓴다.
 *
 * 여기는 **명령을 만들기만** 한다. 실행은 앱이 한다 —
 * 프로세스를 띄우는 코드에는 테스트가 안 붙지만 무엇을 띄울지에는 붙는다.
 */

/** 경로에 공백·한글이 들어가므로 구분자는 탭이다. */
const SEPARATOR = '\t';

/** `wsl.exe -e` 는 셸을 거치지 않는다 — 인용부호 해석이 끼어들지 않아 인자가 그대로 간다. */
function wsl(distro, args) {
  const prefix = distro ? ['-d', distro] : [];
  return { executable: 'wsl.exe', arguments: [...prefix, '-e', 'tmux', ...args] };
}

/**
 * **`-u` 를 뺄 수 없다.** `wsl.exe -e` 는 로그인 셸을 거치지 않아 LANG 이 없을 수 있고,
 * 그때 tmux 3.7 은 포맷 출력의 탭을 `_` 로 바꾼다 — 페인이 0개로 읽힌다(맥 2026-10-12 실측).
 */
export function listPanes(distro) {
  return wsl(distro, [
    '-u', 'list-panes', '-a', '-F',
    ['#{session_name}', '#{pane_id}', '#{pane_current_command}', '#{pane_current_path}'].join(SEPARATOR),
  ]);
}

/**
 * **어긋난 줄은 버린다.** 로그인 셸을 거치면 rc 의 경고가 섞여 들어오고,
 * `wsl.exe` 자체도 상태 메시지를 낼 수 있다. 그걸 페인으로 오해하면 없는 페인에
 * 키를 보내게 된다.
 */
export function parsePanes(output) {
  return output.split('\n').flatMap((line) => {
    const fields = line.replace(/\r$/, '').split(SEPARATOR);
    if (fields.length !== 4) return [];
    const [session, id, command, path] = fields;
    if (!id.startsWith('%') || !path) return [];
    return [{ id, session, command, path, ...derived(path, session) }];
  });
}

function derived(path, session) {
  const name = path.split('/').filter(Boolean).pop() ?? '';
  return {
    displayName: name || session,
    isWorktree: path.includes('/.worktrees/'),
  };
}

/** **지금 보이는 한 장.** claude 는 alternate screen 이라 스크롤백이 없다. */
export function capture(distro, pane) {
  return wsl(distro, ['capture-pane', '-p', '-t', pane]);
}

/**
 * **모든 페인을 한 번에.** tmux 는 `;` 를 독립 인자로 주면 명령을 이어 실행한다.
 *
 * 맥에서 재 보니 프로세스를 한 번 띄우는 데 75ms 가 들어(셸의 30배) 페인 12개에
 * 930ms 였다. 윈도우는 `wsl.exe` 를 한 겹 더 거치므로 **더 비쌀 것이다** —
 * 묶는 값이 그만큼 크다.
 *
 * 마커에 `%` 를 직접 넣으면 tmux 가 먹으므로 `#{pane_id}` 로 채우게 한다(실측).
 */
export function captureAll(distro, panes, marker) {
  if (!panes.length) return null;
  const args = [];
  for (const pane of panes) {
    if (args.length) args.push(';');
    args.push('display-message', '-p', '-t', pane, `${marker}#{pane_id}${marker}`);
    args.push(';', 'capture-pane', '-p', '-t', pane);
  }
  return wsl(distro, args);
}

export function parseCaptures(output, marker) {
  const captures = {};
  let current = null;
  let buffer = [];
  const flush = () => {
    if (current !== null) captures[current] = buffer.join('\n').replace(/^\n+|\n+$/g, '');
    buffer = [];
  };
  for (const raw of output.split('\n')) {
    const line = raw.replace(/\r$/, '');
    const text = line.trim();
    if (text.startsWith(marker) && text.endsWith(marker) && text.length > marker.length * 2) {
      flush();
      current = text.slice(marker.length, text.length - marker.length);
    } else if (current !== null) {
      buffer.push(line);
    }
    // 마커 앞의 줄은 버린다 — rc 경고·wsl 안내가 섞여 들어온다.
  }
  flush();
  return captures;
}

/**
 * 여러 키는 **한 번의 호출**로 — 나눠 보내면 그사이 화면이 바뀐다.
 *
 * **사용자가 친 글자(`{ literal }`)는 `-l` 로 보낸다.** `-l` 없이 보내면 tmux 가 먼저
 * **키 이름으로 해석**한다. 누가 답으로 「Enter」 나 「Up」 이라고 쓰면 그게 글자가
 * 아니라 키로 나가고, 그 순간 엉뚱한 선택지가 확정된다.
 *
 * `-l` 은 호출 단위라 한 번에 섞을 수 없어, tmux 의 명령 이어쓰기(`;`)로 한 호출
 * 안에서 구간을 나눈다.
 */
export function sendKeys(distro, pane, keys) {
  const args = [];
  let pending = [];
  const flush = () => {
    if (!pending.length) return;
    if (args.length) args.push(';');
    args.push('send-keys', '-t', pane, ...pending);
    pending = [];
  };
  for (const key of keys) {
    if (key && typeof key === 'object' && typeof key.literal === 'string') {
      flush();
      if (args.length) args.push(';');
      args.push('send-keys', '-t', pane, '-l', key.literal);
    } else {
      pending.push(key);
    }
  }
  flush();
  return wsl(distro, args);
}

/**
 * 글자를 친 뒤 **화면이 따라올 때까지 기다리는 시간**(ms).
 *
 * 실측 2026-09-22(맥·같은 tmux 경로): 자리 이동(`4`)·글자·확정(`Enter`) 을 한 번에
 * 보내면 claude 가 셋을 **같은 화면 상태로** 처리해서, 글자는 어디에도 안 들어가고
 * 원래 골라져 있던 1번이 확정됐다(두 번 재현). 0.4초씩 띄우자 친 글자가 그대로 들어갔다.
 */
export const STEP_PAUSE_MS = 400;

/**
 * **글자가 섞이면 나눠 보낸다.** 키만이면 예전처럼 한 번이다.
 *
 * 부르는 쪽은 단계 사이에 `STEP_PAUSE_MS` 만큼 쉰다.
 */
export function sendSteps(distro, pane, keys) {
  const steps = [];
  let run = [];
  const flush = () => {
    if (!run.length) return;
    steps.push(sendKeys(distro, pane, run));
    run = [];
  };
  for (const key of keys) {
    // 글자와 번호는 **한 단계씩**. 번호 여러 개를 한 번에 보내면 claude 가 같은 화면
    // 상태로 처리해 체크 토글이 통째로 사라졌다(실측 2026-09-30, 여러 개 고르는 문항).
    const literal = key && typeof key === 'object' && typeof key.literal === 'string';
    if (literal || (typeof key === 'string' && /^\d$/.test(key))) {
      flush();
      steps.push(sendKeys(distro, pane, [key]));
    } else {
      run.push(key);
    }
  }
  flush();
  return steps;
}

/** 답할 때 그 터미널 창이 앞으로 나오는가. tmux 는 아니다. */
export const stealsFocusOnSend = false;
