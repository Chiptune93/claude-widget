import { watch } from 'node:fs';
import { mkdir, stat } from 'node:fs/promises';

/** 이벤트는 합치되 읽는 동안 생긴 이벤트는 다음 읽기로 넘긴다. */
export class SpoolWatcher {
  constructor(path, onChange, { debounceMs = 80, recoveryMs = 15000 } = {}) {
    this.path = path; this.onChange = onChange; this.debounceMs = debounceMs; this.recoveryMs = recoveryMs;
    this.epoch = 0; this.status = '중지'; this.lastError = null; this.lastReceivedAt = null;
    this.busy = false; this.dirty = false;
  }
  async start() {
    this.stop(); const epoch = this.epoch; this.active = true;
    await this.bind(epoch);
    if (!this.active || epoch !== this.epoch) return;
    this.trigger(); this.recover(epoch);
  }
  async bind(epoch) {
    try {
      await mkdir(this.path, { recursive: true, mode: 0o700 });
      const current = await stat(this.path);
      if (!this.active || epoch !== this.epoch) return;
      const identity = `${current.dev}:${current.ino}`;
      if (this.watcher && this.identity === identity) return;
      this.watcher?.close();
      this.watcher = watch(this.path, (_event, name) => {
        if (!this.active || epoch !== this.epoch) return;
        // claim/ack 파일 변화는 자기 자신이 만든 이벤트다.
        if (name && !String(name).endsWith('.json')) return;
        this.trigger();
      });
      const watched = this.watcher;
      this.identity = identity; this.status = '감시 중';
      this.watcher.on('error', (error) => {
        if (epoch !== this.epoch || this.watcher !== watched) return;
        this.lastError = error.code ?? 'WATCH_ERROR'; this.lastErrorAt = Date.now(); this.status = '복구 대기';
        this.watcher?.close(); this.watcher = null;
      });
      this.watcher.on('close', () => {
        if (epoch === this.epoch && this.active && this.watcher === watched) {
          this.watcher = null; this.status = '복구 대기';
        }
      });
    } catch (error) {
      if (this.active && epoch === this.epoch) { this.lastError = error.code ?? 'WATCH_ERROR'; this.lastErrorAt = Date.now(); this.status = '복구 대기'; }
    }
  }
  trigger() {
    if (!this.active) return;
    this.dirty = true;
    if (this.busy || this.debounce) return;
    this.debounce = setTimeout(() => { this.debounce = null; void this.drain(); }, this.debounceMs);
  }
  async drain() {
    if (!this.active || this.busy) return;
    const epoch = this.epoch; this.busy = true; this.dirty = false;
    const isCurrent = () => this.active && epoch === this.epoch;
    this.inflight = Promise.resolve().then(() => isCurrent() ? this.onChange({ isCurrent }) : undefined);
    try { await this.inflight; }
    catch (error) { if (isCurrent()) { this.lastError = error.code ?? 'READ_ERROR'; this.lastErrorAt = Date.now(); } }
    finally {
      this.busy = false;
      if (this.active && this.dirty) this.trigger();
    }
  }
  idle() { return this.inflight?.catch(() => {}) ?? Promise.resolve(); }
  recover(epoch) {
    this.recovery = setTimeout(async () => {
      if (!this.active || epoch !== this.epoch) return;
      await this.bind(epoch);
      if (!this.active || epoch !== this.epoch) return;
      this.trigger(); this.recover(epoch);
    }, this.recoveryMs);
  }
  stop() {
    this.active = false; this.epoch++; this.dirty = false;
    clearTimeout(this.debounce); clearTimeout(this.recovery); this.debounce = null;
    this.watcher?.close(); this.watcher = null; this.status = '중지';
  }
}
