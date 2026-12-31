import { readdir, readFile, rm, mkdir, rename, lstat } from 'node:fs/promises';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { parseRecord } from '../src/spool.js';
import { serialFile } from './file-queue.js';

async function claimSpool(dir) {
  let names;
  try { names = await readdir(dir); } catch { return []; }
  const paths = [];
  for (const name of names) {
    if (name.endsWith('.processing')) { paths.push(join(dir, name)); continue; }
    if (!name.endsWith('.json')) continue;
    const path = join(dir, name);
    const claimed = `${path}.${randomUUID()}.processing`;
    try { await rename(path, claimed); paths.push(claimed); } catch {}
  }
  return paths;
}

async function load(dir, excludedPaths) {
  const claimed = await claimSpool(dir);
  return Promise.all(claimed.filter((path) => !excludedPaths.has(path)).map(async (path) => {
    try {
      const stat = await lstat(path);
      if (!stat.isFile() || stat.isSymbolicLink() || stat.size > 262144) return { path, record: null, unreadable: true };
      return { path, record: parseRecord(await readFile(path, 'utf8')), unreadable: false };
    } catch { return { path, record: null, unreadable: true }; }
  }));
}
export function loadSpool(dir, excludedPaths = new Set()) { return serialFile(dir, () => load(dir, excludedPaths)); }
export function consumeSpool(dir, livePanes, alreadyReported, excludedPaths = new Set()) {
  return serialFile(dir, async () => {
    const claimed = await load(dir, excludedPaths);
    return {
      records: alreadyReported ? [] : claimed.map(({ record }) => record).filter(Boolean),
      reported: true,
      paths: claimed.filter(({ unreadable }) => !unreadable).map(({ path }) => path),
      unreadable: claimed.some(({ unreadable }) => unreadable),
      acknowledge: () => serialFile(dir, async () => {
        for (const { path, unreadable } of claimed) {
          if (!unreadable) try { await rm(path); } catch {}
        }
      }),
    };
  });
}
export async function ensureSpoolDir(dir) { await mkdir(dir, { recursive: true, mode: 0o700 }); }
