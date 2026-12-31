/**
 * **기다리는 순서를 지키는 자리.**
 *
 * 페인이 열 개 넘게 도는 것이 전제라 둘이 한꺼번에 묻는 일은 예외가 아니라 정상이다.
 * 그때 나중 것이 앞 것을 덮으면 먼저 막힌 세션이 조용히 계속 기다린다 —
 * 이 앱을 만드는 이유 자체가 무너진다.
 */

/**
 * 답을 보낸 뒤 이 시간 동안은 같은 요청의 관측을 믿지 않는다.
 * 키를 보내도 claude 가 화면을 다시 그리기까지 시간이 걸려서, 그사이 폴링은
 * **이미 답한 프롬프트**를 본다. 억제하지 않으면 답하자마자 같은 카드가 다시 뜬다.
 */
const SETTLE_MS = 2000;

export function createQueue() {
  return { order: [], byId: new Map(), resolvedAt: new Map() };
}

/** 백엔드 + 페인이 정체성이다 — 페인 번호는 터미널마다 따로 매겨진다. */
export const requestId = (request) => `${request.backend}:${request.pane.id}`;

export const items = (queue) => queue.order.map((id) => queue.byId.get(id)).filter(Boolean);
export const front = (queue) => items(queue)[0] ?? null;
export const waitingCount = (queue) => Math.max(0, items(queue).length - 1);

/**
 * **한 터미널의 관측만 반영한다.**
 *
 * 터미널이 여럿이면 각자 속도가 다르다. 한 바퀴를 모아서 한꺼번에 반영하면
 * 느린 쪽이 끝날 때까지 빠른 쪽 물음도 뜨지 않는다 — 맥에서 재 보니 2.6초가 8.9초가 됐다.
 */
export function observeFrom(queue, observed, backend, now = Date.now()) {
  const others = items(queue).filter((r) => r.backend !== backend);
  return observe(queue, [...others, ...observed], now);
}

/**
 * 이번 관측으로 상태를 맞춘다.
 *
 * **관측에 없는 것은 사라진 것이다** — 사용자가 터미널에서 직접 답했거나 세션이 끝났다.
 * 그 카드를 남겨 두면 없는 프롬프트에 키를 보내게 된다.
 */
export function observe(queue, observed, now = Date.now()) {
  const live = observed.filter((request) => {
    const resolved = queue.resolvedAt.get(requestId(request));
    return resolved === undefined || now - resolved >= SETTLE_MS;
  });
  const seen = new Set(live.map(requestId));

  const order = queue.order.filter((id) => seen.has(id));
  for (const request of live) {
    const id = requestId(request);
    if (!order.includes(id)) order.push(id);
  }
  const byId = new Map(live.map((r) => [requestId(r), r]));
  // 억제 기록도 같이 늙힌다 — 두면 종일 쌓인다.
  const resolvedAt = new Map(
    [...queue.resolvedAt].filter(([, at]) => now - at < SETTLE_MS));
  return { order, byId, resolvedAt };
}

/**
 * 답을 보냈다. **폴링을 기다리지 않고 지금 뺀다** — 카드가 남아 있으면 사용자가
 * 한 번 더 누르고, 그 키는 다음 프롬프트에 꽂힌다.
 */
export function resolve(queue, id, now = Date.now()) {
  const byId = new Map(queue.byId);
  byId.delete(id);
  const resolvedAt = new Map(queue.resolvedAt);
  resolvedAt.set(id, now);
  return { order: queue.order.filter((x) => x !== id), byId, resolvedAt };
}
