/**
 * 설정 파일 읽고 쓰기. **판정 규칙은 `src/settings.js` 에 있고 여기는 파일만 만진다.**
 *
 * 파일이 정본이다 — 앱을 다시 빌드하지 않고 손으로 고칠 수 있어야 한다.
 * 그래서 못 읽는 파일도 앱을 막지 않는다(`parseSettings` 가 기본값으로 메운다).
 */

import { readFile, writeFile, mkdir, rename, rm } from 'node:fs/promises';
import { serialFile } from './file-queue.js';
import { dirname } from 'node:path';
import { randomUUID } from 'node:crypto';
import { parseSettings, DEFAULTS } from '../src/settings.js';

/** 없는 파일·깨진 파일·권한 없는 파일 모두 기본값이다. 앱은 뜬다. */
export function loadSettings(path) { return serialFile(path, async () => {
  try {
    return parseSettings(await readFile(path, 'utf8'));
  } catch {
    return { ...DEFAULTS, gifs: {} };
  }
}); }

/**
 * 저장한다. **읽을 때 쓰는 규칙으로 한 번 걸러서** 쓴다 — 화면에서 들어온 값이
 * 범위를 벗어나 있으면 파일에 그대로 남아 다음 실행을 망친다.
 */
export function saveSettings(path, settings) { return serialFile(path, async () => {
  const clean = parseSettings(JSON.stringify(settings));
  await mkdir(dirname(path), { recursive: true, mode: 0o700 });
  const temporary = `${path}.${randomUUID()}.tmp`;
  try {
    await writeFile(temporary, `${JSON.stringify(clean, null, 2)}\n`, { encoding: 'utf8', mode: 0o600 });
    await rename(temporary, path);
  } catch (error) {
    try { await rm(temporary, { force: true }); } catch {}
    throw error;
  }
  return clean;
}); }
