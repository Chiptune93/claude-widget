/**
 * 훅이 남긴 기록 한 건.
 *
 * `hook/askbox-hook.sh` 가 Claude Code 의 `Notification` 훅에서 떨군다.
 * 알림은 해당 페인을 우선 캡처하는 신호이며 질문의 정본은 터미널 화면이다.
 * 앱이 꺼져 있던 동안의 기록은 시작 시 놓친 알림을 확인하는 데도 쓴다.
 *
 * 맥 판 `MACs/Sources/AskCore/Spool.swift` 와 **같은 규칙·같은 파일 형식**이다.
 */

/** 이보다 오래된 기록은 버린다. **어제 일을 오늘 알려도 할 수 있는 것이 없고**, 쌓인 옛 기록이 오늘의 신호를 묻는다. */
export const MAX_AGE_MS = 12 * 60 * 60 * 1000;

/** 사람이 읽을 이름 — 작업 폴더의 마지막 조각. */
function displayName(cwd, session) {
  const name = String(cwd ?? '').split(/[\\/]/).filter(Boolean).pop() ?? '';
  return name || session || '';
}

/**
 * 훅이 쓴 JSON 한 장을 읽는다. 어긋나면 `null` — 손으로 건드린 파일이 섞일 수 있다.
 *
 * `hook` 안의 것은 **Claude Code 가 준 것 그대로**다. 훅 스크립트가 손대지 않고
 * 통째로 싣는다(그래야 파싱 도구가 필요 없다).
 */
export function parseRecord(text) {
  let object;
  try {
    object = JSON.parse(text);
  } catch {
    return null;
  }
  if (!object || typeof object !== 'object') return null;

  const pane = object.pane;
  const ts = object.ts;
  const hook = object.hook;
  if (typeof pane !== 'string' || !pane) return null;
  if (typeof ts !== 'number' || !Number.isFinite(ts)) return null;
  if (!hook || typeof hook !== 'object') return null;

  const session = typeof object.tmuxSession === 'string' ? object.tmuxSession : '';
  const cwd = typeof hook.cwd === 'string' ? hook.cwd : '';
  return {
    pane,
    distro: typeof object.distro === 'string' ? object.distro : '',
    session,
    at: ts * 1000,
    message: typeof hook.message === 'string' ? hook.message : '',
    /** `permission_prompt` 처럼 훅이 알려주는 종류. 없을 수도 있다. */
    kind: typeof hook.notification_type === 'string' ? hook.notification_type : null,
    cwd,
    displayName: displayName(cwd, session),
  };
}

/**
 * **승인을 기다리느라 막힌 것인가**, 아니면 그냥 입력을 기다리는 중인가.
 *
 * 훅은 둘 다 보낸다(`permission_prompt` · 유휴 알림). 같게 세면 「멈춰 있었다」 가
 * 부풀어 정작 결재가 필요했던 건이 묻힌다 — 유휴는 기록만 남기고 세지 않는다.
 */
export const isPermissionPrompt = (record) => record.kind === 'permission_prompt';

/**
 * **놓친 것** — 훅은 기록했는데 지금 그 페인이 묻고 있지 않은 것.
 *
 * 지금 묻고 있는 것은 빼야 한다. 그건 카드가 이미 보여 주고 있어서, 「놓쳤다」 고
 * 또 말하면 같은 일을 두 번 알리는 셈이다.
 */
export function missed(records, livePanes, now = Date.now()) {
  const live = livePanes instanceof Set ? livePanes : new Set(livePanes ?? []);
  return records
    .filter((r) => now - r.at < MAX_AGE_MS)
    .filter((r) => !live.has(r.pane))
    .sort((a, b) => b.at - a.at);
}

/** 안내로 띄울 것 — **승인 대기만.** */
export const blocking = (records) => records.filter(isPermissionPrompt);

/** 화면에 띄울 한 줄. 세는 것은 **승인 대기뿐**이다. */
export const summary = (count) =>
  (count > 0 ? `자리를 비운 사이 승인 ${count}건이 멈춰 있었습니다` : null);
