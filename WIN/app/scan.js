/**
 * 한 바퀴 훑기 — 페인 목록 → 화면 → 프롬프트.
 *
 * 맥 판 `MACs/Sources/Askbox/AskModel.swift` 의 `scanResult` 와 **같은 절차**다.
 * 한쪽만 고치면 두 판이 다른 것을 본다.
 *
 * `run` 을 인자로 받는다. 그래야 창 없이 테스트로 덮인다 — 이 저장소에서
 * 「될 것이다」 는 근거가 아니다.
 */

import { randomUUID } from 'node:crypto';
import { listPanes, parsePanes, capture, captureAll, parseCaptures } from '../src/wsl-backend.js';
import { parsePrompt } from '../src/prompt-parse.js';

/**
 * **마커는 실행할 때마다 새로 만든다.**
 *
 * 고정 문자열을 쓰면 **그 문자열이 어느 페인 화면에 떠 있을 때** 경계를 잘못 잡는다.
 * 앞뒤의 `\x1E`(record separator)는 터미널 화면에 나올 일이 없는 글자다.
 */
const freshMarker = () => `${randomUUID()}`;

/**
 * 화면을 모아 온다. **묶을 수 있으면 한 번에** — 프로세스를 띄우는 값이 캡처보다
 * 30배 크다(맥 실측 75ms vs 2.5ms). `wsl.exe` 를 한 겹 더 거치는 윈도우는 더 비싸다.
 *
 * 묶어 뜨기가 실패하면 하나씩 간다. 한 번 실패했다고 그 바퀴를 통째로 버리면
 * 답해야 할 물음이 화면에서 사라진다.
 */
async function captureScreens(run, distro, paneIds) {
  const marker = freshMarker();
  const batched = await run(captureAll(distro, paneIds, marker));
  if (batched.ok) {
    const captures = parseCaptures(batched.out, marker);
    if (paneIds.every((id) => Object.hasOwn(captures, id))) return { screens: captures, failedPaneIds: [] };
  }
  const screens = {};
  const failedPaneIds = [];
  for (const id of paneIds) {
    const one = await run(capture(distro, id));
    if (one.ok) screens[id] = one.out;
    else failedPaneIds.push(id);
  }
  return { screens, failedPaneIds };
}

/**
 * 한 바퀴의 결과.
 *
 * `reachable` 이 거짓이면 **부르는 쪽은 큐를 건드리지 않는다.** 빈 관측으로
 * 처리하면 답해야 할 카드가 사라지고, 사용자는 위젯이 죽은 줄 안다.
 */
export async function scanOnce(run, distro, targetPaneIds = null) {
  const listing = await run(listPanes(distro));
  // `wsl.exe` 는 자기 오류(배포판 없음 등)를 stdout 에 쓴다 — stderr 가 비면 그쪽이 단서다.
  if (!listing.ok) return { reachable: false, panes: [], requests: [], error: listing.err || listing.out };

  const allPanes = parsePanes(listing.out);
  const panes = targetPaneIds ? allPanes.filter((pane) => targetPaneIds.includes(pane.id)) : allPanes;
  const scanned = targetPaneIds ? { scannedPaneIds: targetPaneIds } : {};
  if (!panes.length) return { reachable: true, panes: [], requests: [], failedPaneIds: [], ...scanned };

  const { screens, failedPaneIds } = await captureScreens(run, distro, panes.map((p) => p.id));
  const requests = [];
  for (const pane of panes) {
    const screen = screens[pane.id];
    if (screen === undefined) continue;
    const prompt = parsePrompt(screen);
    if (!prompt) continue;
    requests.push({ source: 'capture', backend: 'wsl', pane, prompt });
  }
  return { reachable: true, panes, requests, failedPaneIds, ...scanned };
}
