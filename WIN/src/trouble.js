/**
 * **터미널을 볼 수 없을 때 무엇이라고 말하는가.**
 *
 * 맥 판 `AskCore/TerminalSurface.swift` 의 `BackendHealth.notice(for:)` 와 같은 자리다.
 * 규칙이므로 `src/` 에 둔다 — 창이 바뀌어도 이 문장들은 남아야 하고, 테스트로 덮인다.
 *
 * 맥에서 얻은 둘을 그대로 지킨다:
 *
 * 1. **제목과 고칠 방법을 가른다.** 「없습니다」 만으로는 사용자가 할 수 있는 일이
 *    없다. 안내가 말할 것은 *무엇이 안 되는가* 와 *무엇을 하면 되는가* 둘이다.
 * 2. **갈래를 나눈다.** 「찾지 못했습니다」(아예 없다)와 「붙지 못했습니다」(있는데
 *    응답이 없다)는 할 일이 다르다 — 앞은 설치, 뒤는 실행 확인이다.
 */

/** 이 판의 백엔드 이름. 맥의 `kind.title`(tmux · iTerm2 …) 에 해당한다. */
export const BACKEND_TITLE = 'WSL 안의 tmux';

/**
 * **원문 오류로 원인을 좁힌다.** 윈도우는 `wsl.exe` 한 길이라 무엇이라고 답했는지가
 * 유일한 단서다. 순서가 중요하다 — tmux 의 `error connecting to … (No such file or
 * directory)` 는 「파일 없음」 을 품고 있지만 tmux 가 **깔려 있다**는 증거다.
 *
 * 실측(2026-09-30, 사용자 기계): Ubuntu 가 기본 배포판이고 tmux 3.4 가 깔려 있는데
 * `wsl -e tmux list-panes -a` 가 `error connecting to /tmp/tmux-1000/default` 로 끝났다.
 * 옛 안내는 「WSL 이 떠 있는지, tmux 세션이 있는지」 로만 말해 어디를 봐야 할지 몰랐다.
 */
const CAUSES = [
  ['no-server', /no server running|error connecting to/i],
  ['no-wsl', /ENOENT|WSL_E_WSL_OPTIONAL_COMPONENT_REQUIRED|Subsystem for Linux is not installed|설치되어 있지 않/i],
  ['no-distro', /no installed distributions|설치된 배포|WSL_E_DISTRO_NOT_FOUND|no distribution with the supplied name|이름의 배포/i],
  ['no-tmux', /execvpe\(?tmux|tmux: (command )?not found|tmux: No such file/i],
  ['not-found', /찾을 수 없|not found/i],
];

/** 원인 하나. 모르면 `'unknown'`. */
export function troubleCause(error) {
  const text = String(error ?? '');
  if (!text) return 'unknown';
  return CAUSES.find(([, pattern]) => pattern.test(text))?.[0] ?? 'unknown';
}

/**
 * `wsl.exe` 를 **아예 부르지 못한** 것인가, 부르긴 했는데 **tmux 가 대답을 안 한** 것인가.
 *
 * 앞이면 WSL·배포판·tmux 가 없는 것 — 설치할 일이다. 뒤는 있는데 세션이 안 떠 있거나
 * 응답이 없는 것 — 실행을 확인할 일이다. **갈라야 하는 이유는 사용자가 할 일이 다르기 때문이다.**
 */
export function troubleKind(error) {
  const cause = troubleCause(error);
  return ['no-wsl', 'no-distro', 'no-tmux', 'not-found'].includes(cause) ? 'missing' : 'unreachable';
}

/** 어느 배포판을 봤는가. 비어 있으면 기본 배포판이다 — 사용자가 가장 자주 헷갈리는 곳. */
const where = (distro) => (distro ? `배포판 '${distro}'` : 'WSL 기본 배포판');

function advice(cause, distro) {
  const place = where(distro);
  switch (cause) {
    case 'no-server':
      return `${place} 에 tmux 는 있지만 떠 있는 세션이 없습니다. 그 배포판에서 tmux 를 먼저 실행하고, `
        + '그 안에서 claude 를 실행하세요. sudo 로 띄웠거나 -L · TMUX_TMPDIR 로 소켓을 바꿨으면 보이지 않습니다.';
    case 'no-wsl':
      return 'WSL 이 설치돼 있지 않습니다. WSL 을 깔고 그 안에 tmux 를 넣은 뒤 다시 실행하세요.';
    case 'no-distro':
      return distro
        ? `${place} 를 찾지 못했습니다. 설정에서 설치된 배포판을 고르세요.`
        : '설치된 WSL 배포판이 없습니다. 배포판(예: Ubuntu)을 깔고 그 안에 tmux 를 넣으세요.';
    case 'no-tmux':
      return `${place} 에 tmux 가 없습니다. 그 배포판에서 sudo apt install tmux 로 깔거나, `
        + `설정에서 tmux 가 있는 배포판을 고르세요.${distro ? '' : ' 설정의 배포판이 비어 있으면 WSL 기본 배포판을 봅니다.'}`;
    case 'not-found':
      return `WSL 을 깔고 그 안에 tmux 를 넣은 뒤 다시 실행하세요. 지금 보는 곳: ${place}.`;
    default:
      return `WSL 이 떠 있는지, ${place} 에 tmux 세션이 있는지 확인하세요.`;
  }
}

/**
 * 화면에 띄울 안내. 맥과 **같은 모양**(`{ title, detail }`)이다.
 *
 * `detail` 에는 원문 오류도 함께 남긴다 — 윈도우는 `wsl.exe` 한 길이라 **무엇이라고
 * 답했는지**가 유일한 단서다. `distro` 는 설정의 배포판(비면 기본 배포판).
 */
export function troubleNotice(error, { distro = '' } = {}) {
  const cause = troubleCause(error);
  const kind = troubleKind(error);
  const raw = String(error ?? '').trim();
  const title = `${BACKEND_TITLE}: ${kind === 'missing' ? '찾지 못했습니다' : '붙지 못했습니다'}`;
  const text = advice(cause, distro);
  return { title, detail: raw ? `${text}\n${raw}` : text };
}
