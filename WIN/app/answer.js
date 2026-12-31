/**
 * 답을 보내는 절차.
 *
 * 맥 판 `MACs/Sources/Askbox/AskModel.swift` 의 `answer` 와 **같은 절차**다.
 * 여기 있는 단계는 하나하나가 실측에서 나왔다 — 줄이면 그때 겪은 사고가 돌아온다.
 */

import { capture, sendKeys, sendSteps, STEP_PAUSE_MS } from '../src/wsl-backend.js';
import {
  parsePrompt, isSameQuestion, keystrokesToSelect, keystrokesToType, keystrokesToCheck, cancelKeystrokes,
} from '../src/prompt-parse.js';

const wait = (ms) => new Promise((done) => setTimeout(done, ms));

/**
 * **보내기 직전에 화면을 한 번 더 본다.**
 *
 * 카드가 뜬 뒤 사용자가 터미널에서 먼저 답할 수 있다(그쪽이 더 빠를 때가 많다).
 * 그 사이에 카드를 누르면 키가 **다음 프롬프트**에 꽂혀, 보지도 않은 것을 승인하게
 * 된다. 캡처 한 번이면 막을 수 있는 사고다.
 *
 * 돌려주는 것:
 * - `{ sent: true, steps }` — 보냈다
 * - `{ sent: false, reason: 'changed' }` — 화면이 바뀌었다. 부르는 쪽은 다시 훑는다
 * - `{ sent: false, reason: 'unreadable' }` — 화면을 못 읽었다
 * - `{ sent: false, reason: 'no-keys' }` — 보낼 키가 없다(빈 글자 등)
 */
export async function answerRequest({
  run, distro, request, target = null, text = null, checked = null, sleep = wait,
}) {
  const shown = request.prompt;
  const pane = request.pane.id;

  const fresh = await run(capture(distro, pane));
  if (!fresh.ok) return { sent: false, reason: 'unreadable' };
  const now = parsePrompt(fresh.out);
  if (!now || !isSameQuestion(now, shown)) return { sent: false, reason: 'changed' };

  // **여러 개를 고르는 문항.** 체크할 번호로 맞추고 넘어간다 — 키는 지금 화면으로 계산한다.
  if (checked !== null) {
    const boxes = new Set(now.options.filter((o) => o.isChecked !== null).map((o) => o.number));
    if (!now.multiSelect || !checked.every((n) => boxes.has(n))) return { sent: false, reason: 'changed' };
    const keys = keystrokesToCheck(now, checked);
    if (!keys) return { sent: false, reason: 'no-keys' };
    return sendAll(run, distro, pane, keys, sleep);
  }

  // 커서는 **지금 화면 기준**이어야 한다. 사용자가 화살표로 옮겨 놨을 수 있다.
  const current = now.options.find((o) => o.isSelected)?.number ?? 1;
  const selected = now.options.find((o) => o.number === target);
  if (!selected || (text !== null && !selected.isTextInput)) {
    return { sent: false, reason: 'invalid-target' };
  }
  const keys = text === null
    ? keystrokesToSelect(target, current, now.isNumbered)
    : keystrokesToType(text, target, current, now.isNumbered);
  if (!keys) return { sent: false, reason: 'no-keys' };

  return sendAll(run, distro, pane, keys, sleep);
}

/**
 * **글자·번호가 섞이면 단계가 나뉜다.** 한 호출로 보내면 claude 가 같은 화면 상태로
 * 처리해서 친 글자가 버려지거나(두 번 재현) 체크 토글이 사라진다(2026-09-30 재현).
 */
async function sendAll(run, distro, pane, keys, sleep) {
  const steps = sendSteps(distro, pane, keys);
  for (const [index, step] of steps.entries()) {
    if (index > 0) await sleep(STEP_PAUSE_MS);
    const result = await run(step);
    if (!result.ok) return { sent: false, reason: 'failed', steps: index, error: result.err };
  }
  return { sent: true, steps: steps.length };
}

/** 물러나기도 응답과 같은 대상 확인을 거친다. */
export async function cancelRequest({ run, distro, request }) {
  const fresh = await run(capture(distro, request.pane.id));
  if (!fresh.ok) return { cancelled: false, reason: 'unreadable' };
  const now = parsePrompt(fresh.out);
  if (!now || !isSameQuestion(now, request.prompt)) return { cancelled: false, reason: 'changed' };
  if (!now.canCancel) return { cancelled: false, reason: 'invalid-target' };
  const result = await run(sendKeys(distro, request.pane.id, cancelKeystrokes()));
  if (!result.ok) return { cancelled: false, reason: 'failed', error: result.err };
  return { cancelled: true };
}
