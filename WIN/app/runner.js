/**
 * **`{executable, arguments}` 를 실제로 띄우는 자리.**
 *
 * 코어(`src/`)는 어디에도 spawn 하지 않는다 — 부를 명령을 **기술자로만** 돌려준다.
 * 그 덕에 파서·큐는 창 틀과 무관하고, 띄우는 방식이 바뀌어도 규칙은 그대로다.
 * 여기가 그 유일한 접점이라, 인코딩 판정도 여기 한 번만 있다.
 *
 * 진단용 `tools/probe.js` 와 출력 디코딩 규칙을 공유한다.
 */

import { spawn } from 'node:child_process';
import { decodeWslOutput } from '../src/decode.js';

/**
 * 한 번 띄우고 결과를 글자로 돌려준다.
 *
 * **바이트로 받아 읽는 자리에서 가른다.** `wsl.exe` 자신의 메시지는 UTF-16LE,
 * 자식(tmux)의 출력은 UTF-8 이라 하나로 정하면 반드시 한쪽이 깨진다 —
 * 실패 사유가 안 읽히면 고장 난 것을 고칠 수 없다(2026-09-22 실측).
 */
export function run({ executable, arguments: args }, {
  timeoutMs = 8000, maxBytes = 8 * 1024 * 1024, signal,
} = {}) {
  return new Promise((resolve) => {
    if (signal?.aborted) {
      resolve({ ok: false, out: '', err: '작업이 취소되었습니다' });
      return;
    }
    const stdout = [];
    const stderr = [];
    let size = 0;
    let error = null;
    let settled = false;
    let timedOut = false;
    let timeout;
    const abort = (message) => {
      if (settled) return;
      error = new Error(message);
      try { child.kill(); } catch {}
      child.stdout?.destroy();
      child.stderr?.destroy();
      const force = setTimeout(() => {
        if (child.exitCode === null) try { child.kill('SIGKILL'); } catch {}
      }, 100);
      force.unref();
      finish(null);
    };
    const finish = (status) => {
      if (settled) return;
      settled = true;
      clearTimeout(timeout);
      signal?.removeEventListener('abort', onAbort);
      resolve({
        ok: status === 0 && !error && !timedOut,
        out: decodeWslOutput(Buffer.concat(stdout)),
        err: timedOut ? '시간 제한을 넘겼습니다' : (error ? String(error) : decodeWslOutput(Buffer.concat(stderr)).trim()),
      });
    };
    let child;
    try { child = spawn(executable, args, { windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] }); }
    catch (cause) { resolve({ ok: false, out: '', err: String(cause) }); return; }
    const onAbort = () => abort('작업이 취소되었습니다');
    const collect = (bucket) => (chunk) => {
      if (settled) return;
      size += chunk.length;
      if (size > maxBytes) { abort('출력 크기 제한을 넘겼습니다'); return; }
      bucket.push(chunk);
    };
    child.stdout.on('data', collect(stdout));
    child.stderr.on('data', collect(stderr));
    child.on('error', (cause) => { error = cause; finish(null); });
    child.on('close', finish);
    signal?.addEventListener('abort', onAbort, { once: true });
    if (signal?.aborted) { onAbort(); return; }
    timeout = setTimeout(() => { timedOut = true; abort('시간 제한을 넘겼습니다'); }, timeoutMs);
  });
}
