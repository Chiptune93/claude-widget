/**
 * 로그인할 때 저절로 뜨게 한다. 맥 판 `MACs/Sources/Askbox/LoginItem.swift` 의 자리다.
 *
 * 맥에서 값을 치르고 배운 둘을 그대로 지킨다:
 *
 * 1. **상태는 OS 에서 읽는다.** 설정 파일에 「켰다」 고 적어 두면, 사용자가 작업 관리자
 *    시작프로그램 탭에서 끈 뒤에도 화면은 켜졌다고 말한다. 정본은 언제나 OS 다.
 * 2. **실패를 삼키지 않는다.** 못 켰으면 화면이 이유를 말해야 한다.
 *
 * **`app.setLoginItemSettings` 를 쓰지 않는다.** 소스로 돌 때(묶지 않은 앱) 그것은
 * 깨끗한 레지스트리에서도 **아무것도 쓰지 않고 실패했다**(2026-09-23 실측: 켜기·끄기
 * 모두 값이 안 생기고 상태도 안 바뀐다). 그런데 Smart App Control 때문에 **소스 실행이
 * 이 앱의 주된 쓰임새**가 됐으므로, 거기서 안 되는 길은 쓸 수 없다.
 *
 * 그래서 `HKCU\...\Run` 을 **직접** 다룬다. 어차피 그 API 가 쓰던 자리와 같은 곳이고,
 * 직접 다루면 **무엇이 적히는지 우리가 안다** — 소스 실행에서는 `electron.exe` 에
 * 앱 폴더를 인자로 줘야 하는데, 그 인자가 빠지면 로그인할 때 맨 Electron 창이 뜬다.
 */

import { run } from './runner.js';
import { serialFile } from './file-queue.js';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
/** `app/` 의 부모 = `package.json` 이 있는 자리. `electron.exe` 에 이걸 줘야 우리 앱이 뜬다. */
const APP_ROOT = join(here, '..');

const RUN_KEY = 'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run';
const VALUE = 'Askbox';
/** `app.setLoginItemSettings` 가 쓰던 이름. 옛 등록이 남아 있으면 같이 치운다. */
const LEGACY_VALUE = 'electron.app.Askbox';

const reg = async (args) => {
  const result = await run({ executable: 'reg.exe', arguments: args }, { timeoutMs: 5000, maxBytes: 1048576 });
  return { ok: result.ok, out: result.out.trim() };
};

/**
 * 로그인할 때 실행될 한 줄.
 *
 * 묶은 앱은 자기 자신이면 되고, 소스로 돌 때는 `electron.exe` + 앱 폴더다.
 * 둘 다 **공백이 든 경로**라 따옴표가 필요하다.
 */
function command(app) {
  return app.isPackaged
    ? `"${process.execPath}"`
    : `"${process.execPath}" "${APP_ROOT}"`;
}

/** 지금 등록된 값. 없으면 `null`. */
async function current() {
  const r = await reg(['query', RUN_KEY, '/v', VALUE]);
  if (!r.ok) return null;
  // `    Askbox    REG_SZ    "C:\...\electron.exe" "C:\...\WIN"`
  const match = r.out.match(/REG_SZ\s+(.*)$/m);
  return match ? match[1].trim() : null;
}

async function readState(app) {
  try {
    const value = await current();
    const wanted = command(app);
    return {
      supported: true,
      enabled: value !== null,
      // **안내와 실패는 다른 칸에 담는다.** 한 칸(`reason`)에 같이 담았더니
      // 「소스에서 돌고 있습니다」 라는 **안내가 실패로 읽혀** 레지스트리는 제대로
      // 바뀌었는데도 종료코드가 1 이 나왔다(2026-09-23 실측). 판정하는 쪽은
      // `error` 만 본다 — `note` 는 읽을거리지 결과가 아니다.
      //
      // 첫 갈래는 **다른 것이 등록돼 있을 때**다. 옛 설치본이 남긴 등록이 그대로
      // 있으면 켜진 줄 알았는데 로그인할 때 엉뚱한(또는 없는) 파일이 뜬다.
      note: value !== null && value !== wanted
        ? `다른 자리가 등록돼 있습니다 — 껐다 켜면 지금 것으로 바뀝니다\n${value}`
        : (app.isPackaged ? null : '소스에서 돌고 있습니다 — 이 폴더를 옮기면 등록이 끊깁니다'),
      error: null,
    };
  } catch (error) {
    return { supported: false, enabled: false, note: null, error: `상태를 읽지 못했습니다 — ${error.message}` };
  }
}

/**
 * 켜거나 끈다. **돌려주는 것은 «시킨 것» 이 아니라 «된 것» 이다** — 레지스트리를 다시
 * 읽어 확인한 상태를 준다. 시킨 값을 그대로 돌려주면 실패가 성공으로 보인다.
 */
export function loginItemState(app) { return serialFile('login-registry', () => readState(app)); }

export function setLoginItem(app, enabled) { return serialFile('login-registry', async () => {
  try {
    if (enabled) {
      // `/f` 로 덮어쓴다 — 경로가 바뀌었을 때 옛 등록이 조용히 남는 것을 막는다.
      await reg(['add', RUN_KEY, '/v', VALUE, '/t', 'REG_SZ', '/d', command(app), '/f']);
    } else {
      await reg(['delete', RUN_KEY, '/v', VALUE, '/f']);
    }
    // 옛 이름으로 남은 등록도 같이 치운다. 두 개가 걸려 있으면 두 번 뜬다.
    await reg(['delete', RUN_KEY, '/v', LEGACY_VALUE, '/f']);
  } catch (error) {
    return { ...await readState(app), error: `바꾸지 못했습니다 — ${error.message}` };
  }

  const after = await readState(app);
  if (after.enabled !== enabled) {
    return { ...after, error: '바꾸지 못했습니다 — 시작프로그램 설정이 막혀 있을 수 있습니다' };
  }
  return after;
}); }
