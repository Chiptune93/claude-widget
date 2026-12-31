import { requestId } from './ask-queue.js';
import { promptToken } from './request-token.js';

const RETRY_OFFSETS = [80, 200, 450, 850, 1300, 1800];
const TRANSITION_MS = 2000;
export const isIntermediateForm = (request) => !!request.prompt.form && !request.prompt.form.isSubmitStage;

/** 전송한 질문이 사라지거나 바뀌는지 제한된 시간 동안 확인한다. */
export class FormTransitions {
  constructor() { this.pending = new Map(); this.failures = new Map(); }
  begin(request, now = Date.now()) {
    this.failures.delete(requestId(request));
    this.pending.set(requestId(request), { request, token: promptToken(request), started: now, attempt: 0 });
  }
  blocks(request, now = Date.now()) {
    const state = this.pending.get(requestId(request));
    return !!state && now < state.started + TRANSITION_MS && state.token === promptToken(request);
  }
  notice(request) {
    return this.failures.get(requestId(request))?.token === promptToken(request)
      ? '답변 확정을 확인하지 못했습니다. 터미널을 확인한 뒤 다시 선택하세요.' : null;
  }
  expiryDeadline() {
    return Math.min(Infinity, ...[...this.pending.values()].map((state) => state.started + TRANSITION_MS));
  }
  deadline() {
    return Math.min(Infinity, ...[...this.pending.values()].map((state) =>
      state.started + (RETRY_OFFSETS[state.attempt] ?? TRANSITION_MS)));
  }
  expire(now = Date.now()) {
    let expired = false;
    for (const [id, state] of this.pending) {
      if (now >= state.started + TRANSITION_MS) { this.pending.delete(id); this.failures.set(id, state); expired = true; }
    }
    return expired;
  }
  due(now = Date.now()) {
    this.expire(now);
    const panes = [];
    for (const [id, state] of this.pending) {
      if (now < state.started + (RETRY_OFFSETS[state.attempt] ?? TRANSITION_MS)) continue;
      panes.push(state.request.pane.id);
      if (now >= state.started + TRANSITION_MS) this.pending.delete(id);
      else this.pending.set(id, { ...state, attempt: state.attempt + 1 });
    }
    return { panes: [...new Set(panes)] };
  }
  protect(queue, result, now = Date.now(), sending = [], captureStartedAt = now) {
    this.expire(now);
    if (!result.reachable) return result;
    const requests = [...result.requests];
    // 키 전송 프로세스가 끝나기 전에 도착한 빈 프레임도 같은 카드로 연결한다.
    for (const request of sending) {
      const id = requestId(request);
      const current = queue.byId.get(id);
      if (!current || promptToken(current) !== promptToken(request)) continue;
      if (result.scannedPaneIds && !result.scannedPaneIds.includes(request.pane.id)) continue;
      if (!requests.some((observed) => requestId(observed) === id)) requests.push(current);
    }
    for (const [id, state] of this.failures) {
      const current = queue.byId.get(id);
      if (!current || promptToken(current) !== state.token) { this.failures.delete(id); continue; }
      if (captureStartedAt <= state.started && !requests.some((request) => requestId(request) === id)) requests.push(current);
    }
    for (const [id, state] of this.pending) {
      if (result.scannedPaneIds && !result.scannedPaneIds.includes(state.request.pane.id)) continue;
      if (result.failedPaneIds?.includes(state.request.pane.id)) continue;
      const fresh = requests.find((request) => requestId(request) === id);
      if (fresh && promptToken(fresh) !== state.token) { this.pending.delete(id); continue; }
      if (!fresh && captureStartedAt <= state.started && queue.byId.has(id)) requests.push(queue.byId.get(id));
      else if (!fresh) this.pending.delete(id);
    }
    return { ...result, requests };
  }
  clear() { this.pending.clear(); this.failures.clear(); }
}
