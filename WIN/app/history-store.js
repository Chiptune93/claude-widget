/**
 * 기록 파일을 읽고 쓴다. **판정 규칙은 `src/history.js` 에 있고 여기는 파일만 만진다.**
 *
 * 기록이 없다고 앱이 멈추지 않는다 — 없는 파일, 못 읽는 파일, 권한 없는 자리 모두
 * 「기록이 없다」 로 본다. 승인 게이트가 기록 때문에 막히는 쪽이 더 나쁘다.
 */

import { appendFile, readFile, writeFile, mkdir, rename, rm } from 'node:fs/promises';
import { serialFile } from './file-queue.js';
import { dirname } from 'node:path';
import { randomUUID } from 'node:crypto';
import { entryLine, parseEntries, recent, needsTrim, trimLines } from '../src/history.js';

/** 기록 저장 결과를 반환한다. 전송은 기록 실패와 별개로 완료될 수 있다. */
export function appendEntry(path, entry) { return serialFile(path, async () => {
  const line = entryLine(entry);
  if (!line) return { written: false, trimmed: false, error: '기록을 JSON으로 만들지 못했습니다' };
  try {
    await mkdir(dirname(path), { recursive: true, mode: 0o700 });
    await appendFile(path, `${line}\n`, { encoding: 'utf8', mode: 0o600 });
  } catch (error) {
    return { written: false, trimmed: false, error: String(error) };
  }
  const trimmed = await trimIfNeeded(path);
  return { written: true, trimmed: trimmed.ok, error: trimmed.error };
}); }

/** 최근 것부터. 없으면 빈 배열. */
export function recentEntries(path, limit = 6) { return serialFile(path, async () => {
  try {
    return recent(parseEntries(await readFile(path, 'utf8')), limit);
  } catch {
    return [];
  }
}); }

/** 상한을 넘으면 앞을 잘라 낸다. 자주 할 일이 아니라 통째로 다시 쓴다. */
async function trimIfNeeded(path) {
  let temporary;
  try {
    const lines = (await readFile(path, 'utf8')).split('\n');
    if (!needsTrim(lines.length)) return { ok: true, error: null };
    temporary = `${path}.${randomUUID()}.tmp`;
    await writeFile(temporary, `${trimLines(lines).join('\n').trimEnd()}\n`, { encoding: 'utf8', mode: 0o600 });
    await rename(temporary, path);
    return { ok: true, error: null };
  } catch (error) {
    if (temporary) try { await rm(temporary, { force: true }); } catch {}
    return { ok: false, error: String(error) };
  }
}
