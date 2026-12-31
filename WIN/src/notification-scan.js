import { items, observe } from './ask-queue.js';

export const isCaptureSignal = (kind) => kind == null || [
  'permission_prompt', 'elicitation_dialog', 'elicitation_url_dialog',
  'agent_needs_input', 'worker_permission_prompt',
].includes(kind);

/** 알림은 화면 확인을 앞당기는 신호다. 답변 대상은 캡처로만 확정한다. */
export class NotificationScanPlan {
  constructor() { this.fullAt = 0; this.waitingAt = 0; this.signals = new Map(); this.version = 0; }
  signal(record, distro, now = Date.now()) {
    if (!isCaptureSignal(record.kind)) return;
    if (record.distro && distro && record.distro !== distro) return;
    if (!distro || !record.distro || !/^%\d+$/.test(record.pane)) {
      this.unmapped = { due: now, attempts: 0, version: ++this.version };
      return;
    }
    this.signals.set(record.pane, { due: now, attempts: 0, version: ++this.version });
  }
  deadline(waiting, now = Date.now()) {
    return Math.max(now, Math.min(this.fullAt, waiting.length ? this.waitingAt : Infinity,
      this.unmapped?.due ?? Infinity, ...[...this.signals.values()].map((signal) => signal.due)));
  }
  next(waiting, now = Date.now(), interval = 2000) {
    if (now >= this.fullAt || (this.unmapped && now >= this.unmapped.due)) {
      this.fullAt = now + 15000;
      this.waitingAt = now + interval;
      return { full: true, panes: null, signals: [], unmapped: this.unmapped && now >= this.unmapped.due ? this.unmapped : null };
    }
    const signals = [...this.signals].filter(([, state]) => now >= state.due);
    const panes = new Set(signals.map(([pane]) => pane));
    if (waiting.length && now >= this.waitingAt) {
      waiting.forEach((pane) => panes.add(pane));
      this.waitingAt = now + interval;
    }
    return panes.size ? { full: false, panes: [...panes], signals } : null;
  }
  complete(task, observed, now = Date.now(), interval = 2000) {
    if (task.unmapped && this.unmapped?.version === task.unmapped.version) {
      this.unmapped = task.unmapped.attempts >= 2 ? null
        : { ...task.unmapped, attempts: task.unmapped.attempts + 1, due: now + Math.min(3000, interval) };
    }
    for (const [pane, state] of task.signals) {
      if (this.signals.get(pane)?.version !== state.version) continue;
      if (observed.includes(pane) || state.attempts >= 2) this.signals.delete(pane);
      else this.signals.set(pane, { ...state, attempts: state.attempts + 1, due: now + Math.min(3000, interval) });
    }
  }
}

export function applyCaptureResult(queue, result) {
  if (!result.reachable) return queue;
  const failed = new Set(result.failedPaneIds ?? []);
  const scanned = result.scannedPaneIds ? new Set(result.scannedPaneIds) : null;
  const retained = items(queue).filter((request) => failed.has(request.pane.id)
    || (scanned && !scanned.has(request.pane.id)));
  return observe(queue, [...retained, ...result.requests]);
}
