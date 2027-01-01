/**
 * **창.** 바탕화면에 상주하는 작은 위젯과 설정 창.
 *
 * 규칙은 한 줄도 여기 없다 — 읽는 것은 `src/`, 훑는 절차는 `app/scan.js`,
 * 보내는 절차는 `app/answer.js` 다. 이 파일이 하는 일은 **창을 띄우고, 주기를 돌리고,
 * 화면에서 온 뜻을 그 절차로 넘기는 것**뿐이다. 그래야 창 틀이 바뀌어도 검증한
 * 것이 남는다.
 */

import { app, BrowserWindow, Menu, Tray, dialog, ipcMain, nativeImage, screen, shell } from 'electron';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { readFile, writeFile } from 'node:fs/promises';
import { SpoolWatcher } from './spool-watcher.js';
import { runtimeDiagnostics } from './diagnostics.js';
import { drainFiles } from './file-queue.js';

import { run } from './runner.js';
import { discoverDistributions } from './terminal-discovery.js';
import { NotificationScanPlan, applyCaptureResult } from '../src/notification-scan.js';
import { FormTransitions } from '../src/form-transition.js';
import { listPanes, parsePanes } from '../src/wsl-backend.js';
import { scanOnce } from './scan.js';
import { answerRequest, cancelRequest } from './answer.js';
import { loadSettings, saveSettings } from './settings-store.js';
import { loginItemState, setLoginItem } from './login-item.js';
import { appendEntry, recentEntries } from './history-store.js';
import { makeEntry } from '../src/history.js';
import { consumeSpool, ensureSpoolDir } from './spool-store.js';
import { missed as spoolMissed, blocking, summary } from '../src/spool.js';
import { troubleNotice } from '../src/trouble.js';
import { placementFor, screenContaining, DEFAULT_PLACEMENT } from '../src/placement.js';
import { createQueue, resolve, requestId, items, front, waitingCount } from '../src/ask-queue.js';
import { clampInterval, widgetState } from '../src/settings.js';
import { promptToken } from '../src/request-token.js';
import { fromWindow, validAnswerPayload, validCheckPayload, validCancelPayload } from '../src/ipc-guard.js';

const here = dirname(fileURLToPath(import.meta.url));

/**
 * **이름은 `whenReady` 전에 정한다.**
 *
 * `app.getPath('userData')` 는 이름에서 나오고 한 번 정해지면 안 바뀐다. 준비된 뒤에
 * 부르면 이미 늦어서, 소스로 돌릴 때는 `%APPDATA%\askbox-core`(package.json 의 name),
 * 묶은 앱은 `%APPDATA%\Askbox`(productName)로 **갈렸다**(2026-09-23 실측).
 * 그러면 설정을 소스에서 고쳐도 설치본이 못 읽는다 — 같은 앱인데 기억이 둘이 된다.
 */
// 표시 이름과 별개로 기존 설정·기록·훅 저장소를 유지한다.
app.setPath('userData', join(app.getPath('appData'), 'Askbox'));
app.setName('claude-widget');
if (!app.requestSingleInstanceLock()) app.quit();

/**
 * 위젯 크기. 카드 폭은 맥 판과 같은 **420** 이고, 여기에 바깥 여백(`--gap` 12)이
 * 양쪽으로 붙는다. 폭이 다르면 같은 물음이 두 판에서 다르게 접혀 글자 수가 달라진다.
 */
const WIDGET_WIDTH = 420 + 12 * 2;
const WIDGET_MIN_HEIGHT = 140;
/** 창이 자라는 끝. 화면 쪽 `#root` 의 `max-height` 와 같은 값이어야 한다(style.css). */
const WIDGET_MAX_HEIGHT = 900;

let widget = null;
let settingsWindow = null;
let tray = null;
let timer = null;
let scanning = false;
let scanPlan = new NotificationScanPlan();
let signalWatcher = null;
let stopping = false;
let shutdownComplete = false;
const pendingActions = new Set();
function trackAction(promise) {
  pendingActions.add(promise);
  const done = () => pendingActions.delete(promise);
  promise.then(done, done);
  return promise;
}
let buildInfo = null;
let lastSignalAt = null;
let lastFailure = null;
let lastProcessCount = 0;
let scanAbort = null;
let startupRecords = [];
let startupPaths = new Set();
let acknowledgeStartup = () => {};
let hasReadStartup = false;
let generation = 0;
const inFlight = new Map();
const formTransitions = new FormTransitions();
let lastObservedAt = null;
let lastScanMs = null;

let settings = { distro: '', pollInterval: 2, gifs: {} };
let queue = createQueue();
/**
 * 마지막 바퀴에서 붙지 못한 이유. **말하지 않으면 사용자는 위젯이 죽은 줄 안다.**
 *
 * 맥 판 `BackendHealth.notice(for:)` 와 같은 모양으로 **제목과 고칠 방법을 가른다** —
 * 「없습니다」 만으로는 사용자가 할 수 있는 일이 없다. `{ title, detail }` 또는 `null`.
 */
let trouble = null;
/**
 * 「확인」 으로 치웠나. **나으면 지운다** — 다시 고장 나면 **다시 말해야 한다**
 * (맥 `AskModel.apply(kind:available:result:)` 의 규칙 그대로).
 */
let troubleDismissed = false;
/** **앱이 꺼져 있던 동안 지나간 것들.** 한 번 보여 주고 치운다. */
let missedRecords = [];
let didConsumeSpool = false;

const settingsPath = () => join(app.getPath('userData'), 'settings.json');
/** 기록. 설정과 **같은 자리**에 둔다 — 「내 것들이 어디 있나」 가 한 곳이어야 한다. */
const historyPath = () => join(app.getPath('userData'), 'history.jsonl');
/** 훅이 떨구는 곳. **WSL 안의 훅이 `/mnt/c` 를 거쳐 여기에 쓴다** — `hook/askbox-hook.sh`. */
const spoolPath = () => join(app.getPath('userData'), 'pending');

// ── 창 ───────────────────────────────────────────────────────────────────────

function createWidget() {
  const { workArea } = screen.getPrimaryDisplay();
  const win = new BrowserWindow({
    width: WIDGET_WIDTH,
    height: WIDGET_MIN_HEIGHT,
    x: workArea.x + workArea.width - WIDGET_WIDTH - 24,
    y: workArea.y + workArea.height - WIDGET_MIN_HEIGHT - 24,
    frame: false,
    transparent: true,
    resizable: false,
    // **작업 표시줄에 자리를 차지하지 않는다.** 이건 앱이 아니라 곁에 두는 물건이다.
    skipTaskbar: true,
    alwaysOnTop: true,
    // 포커스를 뺏으면 타자 중에 끼어든다 — 터미널에서 일하는 사람을 막는 셈이다.
    focusable: true,
    show: false,
    webPreferences: { preload: join(here, 'preload.cjs') },
  });
  win.setAlwaysOnTop(true, 'floating');
  win.loadFile(join(here, 'renderer', 'index.html'));
  win.once('ready-to-show', () => win.show());
  // 바깥 링크는 이 창에서 열지 않는다.
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:/.test(url)) shell.openExternal(url);
    return { action: 'deny' };
  });
  win.webContents.on('will-navigate', (event) => event.preventDefault());
  return win;
}

function openSettings() {
  if (settingsWindow && !settingsWindow.isDestroyed()) {
    settingsWindow.focus();
    return;
  }
  settingsWindow = new BrowserWindow({
    // 맥과 같은 폭(460). 다르면 같은 줄이 다르게 접힌다.
    width: 460,
    height: 780,
    title: 'claude-widget 설정',
    minimizable: false,
    maximizable: false,
    backgroundColor: '#1a1a1c',
    webPreferences: { preload: join(here, 'preload.cjs') },
  });
  settingsWindow.setMenuBarVisibility(false);
  settingsWindow.loadFile(join(here, 'renderer', 'settings.html'));
  settingsWindow.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  settingsWindow.webContents.on('will-navigate', (event) => event.preventDefault());
  settingsWindow.on('closed', () => { settingsWindow = null; });
}

// ── 트레이 ───────────────────────────────────────────────────────────────────

/**
 * **살아 있다는 것을 말하는 자리.**
 *
 * 위젯은 테두리도 작업 표시줄 자리도 없는 물건이라, 꺼지면 **꺼진 줄도 모른다**
 * (2026-09-23 에 실제로 그랬다 — 앱이 죽어 있는데 한참 뒤에 알았다). 맥 README 도
 * 같은 것을 경고한다: 「위젯이 사라진 채로 끝나 「앱이 죽었나」 로 읽힌다」.
 *
 * 그래서 트레이가 하는 일은 셋이다 — **있다고 말하고**, 숨긴 것을 **다시 부르고**,
 * 끝낼 자리를 준다. 맥의 마스코트 우클릭 메뉴(설정 · 종료)에 「보이기/숨기기」 가
 * 더해진 꼴이다. 윈도우에서는 그게 트레이의 몫이다.
 */
/**
 * 상태별 트레이 그림. **화면이 만들어 준다** — `nativeImage` 는 GIF 를 못 읽는데
 * (실측) 트레이에 쓸 것은 앱에 든 마스코트이고, 사용자가 고른 GIF 가 있으면
 * 그것이어야 한다. 캔버스를 거쳐 PNG 로 온다(`renderer.js` 의 `sendTrayIcons`).
 */
let trayImages = {};

function trayTooltip(state) {
  if (state.trouble) return `claude-widget — ${state.trouble.title}`;
  if (!state.waiting) return 'claude-widget — 조용합니다';
  return `claude-widget — 물음 ${state.waiting}건`;
}

function refreshTrayMenu() {
  if (!tray) return;
  const shown = widget && !widget.isDestroyed() && widget.isVisible();
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: shown ? '위젯 숨기기' : '위젯 보이기', click: toggleWidget },
    { label: '설정…', click: openSettings },
    { type: 'separator' },
    { label: '종료', click: () => app.quit() },
  ]));
}

function toggleWidget() {
  if (!widget || widget.isDestroyed()) return;
  if (widget.isVisible()) widget.hide();
  else { widget.show(); widget.setAlwaysOnTop(true, 'floating'); }
  refreshTrayMenu();
}

/**
 * **그림이 도착한 뒤에 만든다.** 마스코트를 PNG 로 바꾸는 일이 화면 쪽에서 일어나므로
 * 창이 뜰 때까지 기다린다(수백 ms). 빈 그림으로 먼저 만들면 트레이에 **투명한 빈 칸**이
 * 잠깐 생기고, 그건 「떴는데 아무것도 없다」 로 읽힌다.
 */
function ensureTray() {
  if (tray || !trayImages.idle) return;
  tray = new Tray(nativeImage.createFromDataURL(trayImages.idle));
  tray.setToolTip('claude-widget — 조용합니다');
  // 왼쪽 클릭은 **보이기/숨기기**. 트레이에 둔 물건의 관습이다.
  tray.on('click', toggleWidget);
  refreshTrayMenu();
}

/**
 * 마스코트 우클릭 메뉴. 맥 판 `AskboxApp.contextMenu()` 와 **같은 차림**이다 —
 * 곧바로 설정을 열어 버리면 **위젯에서 끝낼 길이 없고**, 트레이를 숨겨 둔 사람은
 * 종료할 자리를 못 찾는다(윈도우 11 은 새 트레이 아이콘을 «^» 안에 넣는다).
 */
/**
 * 지금 놓인 자리에서 카드가 자랄 방향. **끌어서 옮길 수 있으니 매번 다시 잰다** —
 * 왼쪽 위에 둔 채 위로 자라면 카드가 화면 밖으로 나간다.
 */
function placement() {
  if (!widget || widget.isDestroyed()) return DEFAULT_PLACEMENT;
  const bounds = widget.getBounds();
  const center = { x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2 };
  const areas = screen.getAllDisplays().map((d) => d.workArea);
  // 어느 화면에도 없으면(모니터를 뗀 자리) 주 화면을 기준으로 둔다 — 그래야 돌아온다.
  const area = screenContaining(center, areas) ?? screen.getPrimaryDisplay().workArea;
  return placementFor(bounds, area);
}

function popupMascotMenu() {
  Menu.buildFromTemplate([
    { label: '설정…', accelerator: 'CommandOrControl+,', click: openSettings },
    { type: 'separator' },
    { label: '종료', accelerator: 'CommandOrControl+Q', click: () => app.quit() },
  ]).popup({ window: widget ?? undefined });
}

// ── 화면으로 내보내는 상태 ────────────────────────────────────────────────────

/**
 * 화면이 그릴 수 있는 모양으로 줄여서 보낸다. **큐 자체를 넘기지 않는다** —
 * Map 은 IPC 를 건너지 못하고, 넘긴다 해도 화면이 규칙을 알 필요가 없다.
 */
function snapshot() {
  const waiting = items(queue).length;
  const current = front(queue);
  return {
    state: widgetState(waiting),
    waiting,
    behind: waitingCount(queue),
    trouble: troubleDismissed ? null : trouble,
    // **자리를 비운 사이 지나간 것들.** 한 번 보여 주고 사용자가 확인하면 치운다.
    missed: missedRecords.map((r) => ({ pane: r.pane, place: r.displayName, at: r.at })),
    missedSummary: summary(missedRecords.length),
    gifs: settings.gifs,
    placement: placement(),
    request: current && {
      id: requestId(current),
      source: 'capture',
      cancelLabel: 'Esc  취소',
      token: promptToken(current),
      inFlight: inFlight.has(requestId(current)) || formTransitions.blocks(current),
      confirming: formTransitions.blocks(current),
      answerNotice: formTransitions.notice(current),
      place: current.pane.displayName ?? current.pane.id,
      paneId: current.pane.id,
      isWorktree: current.pane.isWorktree,
      question: current.prompt.question,
      title: current.prompt.title,
      body: current.prompt.body,
      hiddenLineCount: current.prompt.hiddenLineCount,
      canCancel: current.prompt.canCancel,
      isNumbered: current.prompt.isNumbered,
      // **`.label` 만 보낸다.** 객체를 그대로 넘기면 화면이 `[object Object]` 를 그린다.
      form: current.prompt.form?.label ?? null,
      // 여러 개를 고르는 문항이면 넘어가기 줄 이름(`Next` · `Submit`)만 넘긴다.
      multiSelect: current.prompt.multiSelect ? { advanceLabel: current.prompt.multiSelect.advanceLabel } : null,
      options: current.prompt.options.map((o) => ({
        number: o.number,
        label: o.label,
        isSelected: o.isSelected,
        isTextInput: o.isTextInput,
        isChecked: o.isChecked ?? null,
      })),
    },
  };
}

function push() {
  const state = snapshot();
  if (widget && !widget.isDestroyed()) widget.webContents.send('askbox:state', state);
  if (tray && !tray.isDestroyed()) {
    // 위젯과 **같은 그림**을 쓴다 — 마스코트가 조용/묻는 중/여럿을 이미 말한다.
    const png = trayImages[state.state] ?? trayImages.idle;
    if (png) tray.setImage(nativeImage.createFromDataURL(png));
    tray.setToolTip(trayTooltip(state));
  }
}


/**
 * `--capture <파일>` — **지금 창을 그대로 PNG 로 떨군다.**
 *
 * 투명·GPU 합성 창이라 윈도우의 `PrintWindow` 로는 검정만 나온다(실측 2026-09-23).
 * 화면을 통째로 찍으면 남의 바탕화면까지 찍힌다. 그래서 **창이 자기를 찍게** 한다 —
 * 「보인다고 하더라」 가 아니라 본 것을 근거로 고치기 위한 자리다.
 */
async function captureTo(path, win = widget) {
  // **조용히 빠져나가지 않는다.** 안 찍혔는데 종료코드가 0 이면 「찍었다」 로 읽힌다.
  if (!win || win.isDestroyed()) throw new Error('찍을 창이 없다');
  // 합성기가 아직 준비되지 않으면 `UnknownVizError` 가 난다(실측 2026-09-23) —
  // 갓 띄운 두 번째 창에서 특히 그렇다. 몇 번 다시 해 본다.
  let last;
  for (let attempt = 0; attempt < 4; attempt += 1) {
    if (attempt) await new Promise((r) => setTimeout(r, 800));
    try {
      const image = await win.webContents.capturePage();
      if (image.isEmpty()) throw new Error('빈 그림이 나왔다');
      await writeFile(path, image.toPNG());
      return;
    } catch (error) {
      last = error;
    }
  }
  throw last;
}

// ── 주기 ─────────────────────────────────────────────────────────────────────

/**
 * 한 바퀴. **겹쳐 돌지 않는다** — 느린 바퀴가 끝나기 전에 다음이 시작되면
 * `wsl.exe` 가 쌓이고, 그 값이 캡처보다 30배 비싸다.
 */
async function refresh(task = { full: true, panes: null, signals: [] }) {
  if (scanning) return;
  scanning = true;
  const abort = new AbortController();
  scanAbort = abort;
  const started = generation;
  const beganAt = Date.now();
  let observedPanes = [];
  try {
    let processCount = 0;
    const result = await scanOnce((invocation) => { processCount++; return run(invocation, { signal: abort.signal }); }, settings.distro, task.panes);
    lastProcessCount = processCount;
    if (started !== generation) return;
    if (!result.reachable || result.failedPaneIds?.length) lastFailure = { at: Date.now(), code: result.reachable ? 'CAPTURE_FAILED' : 'TERMINAL_UNREACHABLE' };
    if (!result.reachable) {
      // **붙지 못했으면 큐를 건드리지 않는다.** 빈 관측으로 처리하면 답해야 할
      // 물음이 화면에서 사라진다.
      trouble = troubleNotice(result.error, { distro: settings.distro });
    } else {
      trouble = result.failedPaneIds.length
        ? { title: '일부 페인 화면을 읽지 못했습니다', detail: 'WSL과 tmux 상태를 확인하세요. 이전 카드는 전송 직전에 다시 확인합니다.' }
        : null;
      if (result.failedPaneIds.length === 0) lastObservedAt = Date.now();
      // 나았으면 확인 기록도 지운다 — 다시 고장 나면 **다시 말해야 한다.**
      troubleDismissed = false;
      queue = applyCaptureResult(queue, formTransitions.protect(queue, result, Date.now(), [...inFlight.values()], beganAt));
    }
    // 관측이 온전할 때만 훅 기록을 소비한다. 관측 실패는 놓친 질문으로 볼 수 없다.
    if (task.full && result.reachable && result.failedPaneIds.length === 0) await consumeSpoolOnce(result.requests, started);
    observedPanes = result.requests.map((r) => r.pane.id);
  } catch (error) {
    if (started === generation) { trouble = troubleNotice(String(error), { distro: settings.distro }); lastFailure = { at: Date.now(), code: 'SCAN_FAILED' }; }
  } finally {
    if (started === generation) scanPlan.complete(task, observedPanes, Date.now(), clampInterval(settings.pollInterval) * 1000);
    lastScanMs = Date.now() - beganAt;
    scanning = false;
    if (scanAbort === abort) scanAbort = null;
    push();
    armScan();
  }
}

/**
 * 훅이 남긴 기록을 처리한다. **보고는 뜰 때 한 번뿐이고, 정리는 계속한다** —
 * 자세한 이유는 `app/spool-store.js` 의 `consumeSpool` 에 있다.
 */
async function consumeSpoolOnce(requests, started = generation) {
  const live = new Set(requests.map((r) => r.pane.id));
  if (didConsumeSpool || !hasReadStartup) return;
  const records = startupRecords;
  const acknowledge = async () => { await acknowledgeStartup(); startupRecords = []; startupPaths = new Set(); };
  if (!records.length) { await acknowledge(); didConsumeSpool = true; return; }

  const gone = spoolMissed(records, live);
  // 기록에는 **둘 다** 남긴다 — 나중에 되짚을 때는 유휴도 단서가 된다.
  const saved = await Promise.all(gone.map((record) => appendEntry(historyPath(), makeEntry({
      kind: record.kind === 'permission_prompt' ? 'missed' : 'idle',
      pane: record.pane,
      place: record.displayName,
      question: record.message,
      at: record.at / 1000,
    }))));
  if (stopping || started !== generation || saved.some(({ written }) => !written)) return;
  // **안내로 띄우는 것은 승인 대기뿐.** 유휴까지 세면 숫자가 부풀어 정작 결재가
  // 필요했던 건이 묻힌다.
  missedRecords = blocking(gone);
  await acknowledge();
  didConsumeSpool = true;
}

async function readNotificationSignals({ isCurrent = () => true } = {}) {
  if (stopping || !isCurrent()) return;
  const started = generation;
  const batch = await consumeSpool(spoolPath(), [], false, startupPaths);
  if (stopping || started !== generation || !isCurrent()) return;
  if (batch.unreadable) lastFailure = { at: Date.now(), code: 'SPOOL_READ_FAILED' };
  if (batch.records.length) lastSignalAt = Date.now();
  const records = batch.records.filter((record) => !record.distro || !settings.distro || record.distro === settings.distro);
  const firstRead = !hasReadStartup;
  if (firstRead) {
    startupRecords = records;
    startupPaths = new Set(batch.paths);
    acknowledgeStartup = batch.acknowledge;
    hasReadStartup = true;
  }
  for (const record of records) {
    const age = Date.now() - record.at;
    if (age >= -5000 && age < 120000) scanPlan.signal(record, settings.distro);
  }
  if (!firstRead) await batch.acknowledge();
  scheduleScan();
}

function armScan() {
  clearTimeout(timer);
  if (stopping) return;
  const deadline = scanning ? formTransitions.expiryDeadline()
    : Math.min(scanPlan.deadline(items(queue).map((request) => request.pane.id)), formTransitions.deadline());
  if (Number.isFinite(deadline)) timer = setTimeout(scheduleScan, Math.max(0, deadline - Date.now()));
}

function scheduleScan() {
  clearTimeout(timer);
  if (stopping) return;
  if (formTransitions.expire()) push();
  if (scanning) {
    armScan();
    return;
  }
  const followUp = formTransitions.due();
  let task = scanPlan.next(items(queue).map((request) => request.pane.id), Date.now(), clampInterval(settings.pollInterval) * 1000);
  if (followUp.panes.length) {
    if (!task) task = { full: false, panes: followUp.panes, signals: [] };
    else if (!task.full) task = { ...task, panes: [...new Set([...task.panes, ...followUp.panes])] };
    push();
  }
  if (task) { void refresh(task); armScan(); }
  else armScan();
}

function restartTimer() {
  clearTimeout(timer);
  scanPlan.fullAt = 0;
  scheduleScan();
}

// ── 화면에서 오는 뜻 ─────────────────────────────────────────────────────────

ipcMain.handle('askbox:snapshot', (event) => fromWindow(event, widget) ? snapshot() : null);

/**
 * 창을 내용에 맞춘다. **아래를 고정하고 위로 자란다** — 오른쪽 아래에 두는 물건이라
 * 위쪽이 늘어야 마스코트가 제자리에 남는다. 위로 자라면 작업 표시줄도 안 가린다.
 */
ipcMain.on('askbox:resize', (event, height) => {
  if (!fromWindow(event, widget) || !Number.isFinite(height)) return;
  const next = Math.max(WIDGET_MIN_HEIGHT, Math.min(Math.round(height), WIDGET_MAX_HEIGHT));
  const [, currentHeight] = widget.getSize();
  if (next === currentHeight) return;
  const [x, y] = widget.getPosition();
  // **자라지 않는 쪽 모서리를 붙든다.** 위로 자라면 아래가, 아래로 자라면 위가
  // 제자리에 있어야 마스코트가 손 밑에서 도망가지 않는다.
  const grow = placement().growsUp ? y + (currentHeight - next) : y;
  widget.setBounds({ x, y: grow, width: WIDGET_WIDTH, height: next });
});

/**
 * 여러 개를 고르는 문항의 답 한 건. 번호 답하기(`answer`)와 **같은 절차**다 —
 * 대상 확인 → 보내기 직전 재확인 → 단계별 전송 → 폼 전환 확인.
 * 기록에는 번호만 남긴다(라벨 원문은 옮기지 않는다).
 */
async function check({ id, token, checked }) {
  const request = queue.byId.get(id);
  if (!request) return { sent: false, reason: 'gone' };
  if (token !== promptToken(request)) return { sent: false, reason: 'changed' };
  if (inFlight.has(id) || formTransitions.blocks(request)) return { sent: false, reason: 'busy' };
  if (!request.prompt.multiSelect) return { sent: false, reason: 'invalid-target' };
  inFlight.set(id, request);
  push();
  try {
    const result = await answerRequest({ run, distro: settings.distro, request, checked });
    if (result.sent && queue.byId.has(id) && promptToken(queue.byId.get(id)) === token) {
      formTransitions.begin(request);
      armScan();
    }
    const sorted = [...checked].sort((a, b) => a - b);
    await appendEntry(historyPath(), makeEntry({
      kind: result.sent ? 'answered' : result.reason === 'changed' ? 'changed' : 'failed',
      pane: request.pane.id,
      place: request.pane.displayName ?? request.pane.id,
      question: request.prompt.question,
      choice: sorted.length ? `선택지 ${sorted.join(', ')}` : '선택 없음',
    }));
    if (!result.sent) void refresh();
    return result;
  } finally {
    inFlight.delete(id);
    push();
  }
}

/** 답 한 건. 화면에서 누른 것도, 아래 개발용 플래그도 **같은 이 길로만** 간다. */
async function answer({ id, token, target, text = null }) {
  const request = queue.byId.get(id);
  if (!request) return { sent: false, reason: 'gone' };
  if (token !== promptToken(request)) return { sent: false, reason: 'changed' };
  if (inFlight.has(id) || formTransitions.blocks(request)) return { sent: false, reason: 'busy' };
  if (!Number.isInteger(target) || !request.prompt.options.some((o) => o.number === target)
      || (text !== null && (typeof text !== 'string' || text.length > 20000))) {
    return { sent: false, reason: 'invalid-target' };
  }
  if (text !== null && !request.prompt.options.find((o) => o.number === target).isTextInput)
    return { sent: false, reason: 'invalid-target' };
  inFlight.set(id, request);
  push();
  try {
    const result = await answerRequest({ run, distro: settings.distro, request, target, text });
    if (result.sent && queue.byId.has(id) && promptToken(queue.byId.get(id)) === token) {
      formTransitions.begin(request);
      armScan();
    }
    await appendEntry(historyPath(), makeEntry({
      kind: result.sent ? 'answered' : result.reason === 'changed' ? 'changed' : 'failed',
      pane: request.pane.id,
      place: request.pane.displayName ?? request.pane.id,
      question: request.prompt.question,
      choice: text === null ? `선택지 ${target}` : null,
      choiceNumber: target,
    }));
    if (!result.sent) void refresh();
    return result;
  } finally {
    inFlight.delete(id);
    push();
  }
}

ipcMain.handle('askbox:answer', (event, payload) => {
  if (!fromWindow(event, widget) || !validAnswerPayload(payload))
    return { sent: false, reason: 'invalid-request' };
  return trackAction(answer(payload));
});

ipcMain.handle('askbox:check', (event, payload) => {
  if (!fromWindow(event, widget) || !validCheckPayload(payload))
    return { sent: false, reason: 'invalid-request' };
  return trackAction(check(payload));
});

/** 물러나기 한 건. 화면에서 누른 것도, 개발용 플래그도 **같은 이 길로만** 간다. */
async function cancel({ id, token }) {
  const request = queue.byId.get(id);
  if (!request) return { cancelled: false, reason: 'gone' };
  if (token !== promptToken(request)) return { cancelled: false, reason: 'changed' };
  if (inFlight.has(id) || formTransitions.blocks(request)) return { cancelled: false, reason: 'busy' };
  inFlight.set(id, request);
  push();
  try {
    const result = await cancelRequest({ run, distro: settings.distro, request });
    if (result.cancelled && queue.byId.has(id) && promptToken(queue.byId.get(id)) === token) queue = resolve(queue, id);
    await appendEntry(historyPath(), makeEntry({
      kind: result.cancelled ? 'cancelled' : result.reason === 'changed' ? 'changed' : 'failed',
      pane: request.pane.id,
      place: request.pane.displayName ?? request.pane.id,
      question: request.prompt.question,
    }));
    if (!result.cancelled) void refresh();
    return result;
  } finally {
    inFlight.delete(id);
    push();
  }
}

ipcMain.handle('askbox:cancel', (event, payload) => {
  if (!fromWindow(event, widget) || !validCancelPayload(payload))
    return { cancelled: false, reason: 'invalid-request' };
  return trackAction(cancel(payload));
});

let distributionDiscovery = null;
ipcMain.handle('askbox:terminal-discovery', (event) => {
  if (!fromWindow(event, settingsWindow)) return null;
  if (!distributionDiscovery) {
    distributionDiscovery = discoverDistributions(run).finally(() => { distributionDiscovery = null; });
  }
  return distributionDiscovery;
});

ipcMain.handle('askbox:settings', (event) => fromWindow(event, settingsWindow) ? settings : null);

ipcMain.handle('askbox:save-settings', async (event, next) => {
  if (!fromWindow(event, settingsWindow)
      || !next || typeof next !== 'object' || Array.isArray(next)
      || typeof next.distro !== 'string' || next.distro.length > 256
      || !Number.isFinite(next.pollInterval) || !next.gifs || typeof next.gifs !== 'object')
    throw new Error('잘못된 설정 요청입니다');
  const saved = await saveSettings(settingsPath(), next);
  generation += 1;
  scanAbort?.abort();
  settings = saved;
  // 설정이 바뀌면 보던 것을 버리고 다시 본다 — 배포판이 다르면 페인 번호 체계도
  // 다르다. 섞이면 엉뚱한 곳에 키가 간다.
  queue = createQueue();
  formTransitions.clear();
  scanPlan = new NotificationScanPlan();
  signalWatcher?.trigger();
  restartTimer();
  return settings;
});

ipcMain.handle('askbox:open-settings', (event) => { if (fromWindow(event, widget)) openSettings(); });

/**
 * 설정 화면이 「지금 붙는가」 를 묻는다. **`wsl.exe` 를 실제로 불러 본다** —
 * 위젯의 안내는 확인하면 사라지지만 고장은 그대로다. 사실이 남아 있을 자리가 여기다.
 */
ipcMain.handle('askbox:health', async (event) => {
  if (!fromWindow(event, settingsWindow)) return null;
  const [listing, version] = await Promise.all([
    run(listPanes(settings.distro)), run({ executable: 'wsl.exe', arguments: ['--version'] }),
  ]);
  return {
    installed: !version.out.includes('설치되어 있지 않') && (version.ok || listing.ok),
    reachable: listing.ok,
    tmux: listing.ok ? `페인 ${parsePanes(listing.out).length}개` : null,
    trouble: listing.ok ? null : troubleNotice(listing.err || listing.out, { distro: settings.distro }),
    lastObservedAt,
    lastScanMs,
    settingsPath: settingsPath(),
    diagnostics: runtimeDiagnostics({ version: app.getVersion(), packaged: app.isPackaged, buildInfo,
      watcher: signalWatcher, lastSignalAt, terminalConnected: listing.ok, lastFailure, lastScanMs, lastProcessCount }),
  };
});

ipcMain.handle('askbox:reset-position', (event) => {
  if (!fromWindow(event, settingsWindow) || !widget || widget.isDestroyed()) return false;
  const { workArea } = screen.getPrimaryDisplay();
  const [width, height] = widget.getSize();
  widget.setPosition(Math.max(workArea.x, workArea.x + workArea.width - width - 24),
    Math.max(workArea.y, workArea.y + workArea.height - height - 24));
  widget.show();
  push();
  return true;
});

/** GIF 고르기. **파일 이름만 받는다** — 내용은 화면이 `file://` 로 직접 읽는다. */
ipcMain.handle('askbox:pick-gif', async (event) => {
  if (!fromWindow(event, settingsWindow)) return null;
  const { canceled, filePaths } = await dialog.showOpenDialog(settingsWindow ?? widget, {
    title: '마스코트로 쓸 그림 고르기',
    buttonLabel: '고르기',
    properties: ['openFile'],
    filters: [{ name: '그림', extensions: ['gif', 'png', 'webp', 'jpg', 'jpeg'] }],
  });
  return canceled || !filePaths.length ? null : filePaths[0];
});

ipcMain.handle('askbox:reveal-settings', (event) => {
  if (fromWindow(event, settingsWindow)) shell.showItemInFolder(settingsPath());
});

/**
 * 최근 기록. **승인은 되돌리기 어려운 행위인데 되짚을 기록이 없으면** 위젯은 편하지만
 * 무책임한 도구가 된다.
 */
ipcMain.handle('askbox:history', (event) => fromWindow(event, settingsWindow) ? recentEntries(historyPath(), 6) : []);

/** 사용자가 확인했다. **한 번 보고 나면 자리를 비켜 준다** — 안내가 영구히 떠 있으면 위젯이 그만큼 가려진다. */
ipcMain.handle('askbox:dismiss-missed', (event) => { if (fromWindow(event, widget)) { missedRecords = []; push(); } });
ipcMain.handle('askbox:dismiss-trouble', (event) => { if (fromWindow(event, widget)) { troubleDismissed = true; push(); } });
ipcMain.handle('askbox:mascot-menu', (event) => { if (fromWindow(event, widget)) popupMascotMenu(); });
ipcMain.handle('askbox:reveal-history', (event) => {
  if (fromWindow(event, settingsWindow)) shell.showItemInFolder(historyPath());
});

// 로그인 항목은 **설정 파일이 아니라 OS 가 정본이다.** 그래서 매번 되묻는다.
ipcMain.handle('askbox:login-item', (event) => fromWindow(event, settingsWindow) ? loginItemState(app) : null);
ipcMain.handle('askbox:set-login-item', (event, enabled) => {
  if (!fromWindow(event, settingsWindow) || typeof enabled !== 'boolean')
    throw new Error('잘못된 시작프로그램 요청입니다');
  return setLoginItem(app, enabled);
});

ipcMain.handle('askbox:quit', (event) => { if (fromWindow(event, widget)) app.quit(); });

// ── 생명주기 ─────────────────────────────────────────────────────────────────

/**
 * `claude-widget --login-on` / `--login-off` — **창을 띄우지 않고** 로그인 항목만 바꾸고 끝낸다.
 * 맥 판에도 같은 것이 있다(`claude-widget --login-on`).
 *
 * 윈도우 GUI 앱에는 콘솔이 안 붙어 `console.log` 가 어디에도 안 보인다.
 * 그래서 **결과는 종료코드로 말한다** — 0 은 된 것, 1 은 안 된 것.
 */
const loginFlag = process.argv.find((a) => a === '--login-on' || a === '--login-off');

app.whenReady().then(async () => {

  if (loginFlag) {
    const wanted = loginFlag === '--login-on';
    const result = await setLoginItem(app, wanted);
    const done = !result.error && result.enabled === wanted;
    app.exit(done ? 0 : 1);
    return;
  }

  settings = await loadSettings(settingsPath());
  // 훅이 쓸 자리를 미리 만든다 — 없으면 훅이 조용히 실패한다.
  try { await ensureSpoolDir(spoolPath()); } catch { lastFailure = { at: Date.now(), code: 'SPOOL_DIRECTORY_FAILED' }; }
  widget = createWidget();
  try { buildInfo = JSON.parse(await readFile(join(here, 'build-info.json'), 'utf8')); } catch {}
  signalWatcher = new SpoolWatcher(spoolPath(), readNotificationSignals);
  await signalWatcher.start();

  /**
   * 개발용 — 창을 이 자리에 놓고 시작한다(`--place 24,24`). **자라는 방향은 놓인
   * 자리에서 나오므로**, 끌어 보지 않고는 뒤집히는지 잴 수가 없다. 사람 손 없이
   * 재려면 자리를 지정할 길이 있어야 한다.
   */
  const placeArg = process.argv[process.argv.indexOf('--place') + 1];
  if (process.argv.includes('--place') && placeArg) {
    const [px, py] = placeArg.split(',').map((n) => Number(n.trim()));
    if (Number.isFinite(px) && Number.isFinite(py)) widget.setPosition(px, py);
  }

  // **한 번 하고 끝내는 플래그에는 트레이를 달지 않는다** — 아이콘이 깜박였다 사라진다.
  const oneShot = process.argv.includes('--capture') || process.argv.includes('--answer') || process.argv.includes('--cancel');

  // **그림은 늘 받는다.** 트레이를 안 달 때도 `--capture-tray` 가 이걸 본다.
  ipcMain.on('askbox:tray-icons', (event, icons) => {
    if (!fromWindow(event, widget) || !icons || typeof icons !== 'object'
        || Object.values(icons).some((value) => typeof value !== 'string' || value.length > 500000)) return;
    trayImages = { ...trayImages, ...icons };
    if (oneShot) return;
    ensureTray();
    push();
  });

  if (!oneShot) {
    widget.on('show', refreshTrayMenu);
    widget.on('hide', refreshTrayMenu);
  }

  restartTimer();

  // 개발용 — 한 바퀴 돌고 창을 찍은 뒤 끝낸다.
  // `--capture-settings` 를 붙이면 위젯 대신 **설정 창**을 찍는다.
  const capture = process.argv[process.argv.indexOf('--capture') + 1];
  if (process.argv.includes('--capture') && capture) {
    const wantsSettings = process.argv.includes('--capture-settings');
    // `--capture-tray` — 트레이가 **지금 들고 있는 그림**을 그대로 떨군다.
    // 트레이는 화면이 아니라 셸이 그리므로 창 캡처로는 확인할 길이 없다.
    const wantsTray = process.argv.includes('--capture-tray');
    widget.once('ready-to-show', () => {
      if (wantsSettings) openSettings();
      setTimeout(async () => {
        try {
          if (wantsTray) {
            const png = trayImages[snapshot().state] ?? trayImages.idle;
            if (!png) throw new Error('트레이 그림이 아직 없다');
            await writeFile(capture, Buffer.from(png.split(',')[1], 'base64'));
            app.exit(0);
            return;
          }
          // **`--press <선택자>` — 화면의 그 단추를 실제로 누른다.**
          //
          // 여태 「누르는 것은 사람이 해야 한다」 로 비워 둔 칸이다. 그런데 누르는
          // 길은 짧지 않다 — 클릭 처리기 → preload → IPC → 본체 → push → 다시 그리기.
          // 그중 한 마디만 끊겨도 단추는 **아무 일도 안 하는 단추**가 되고, 그건
          // 눈으로 찍은 그림에는 안 나온다. 그래서 진짜 DOM 이벤트를 쏘고 **그 뒤를
          // 찍어** 무엇이 달라졌는지로 잰다.
          const press = process.argv[process.argv.indexOf('--press') + 1];
          if (process.argv.includes('--press') && press) {
            const found = await widget.webContents.executeJavaScript(
              `(() => { const el = document.querySelector(${JSON.stringify(press)});`
              + ` if (!el) return false; el.click(); return true; })()`);
            if (!found) throw new Error(`누를 것을 못 찾았다: ${press}`);
            // 다시 그려질 틈을 준다 — 본체를 거쳐 돌아오는 길이다.
            await new Promise((done) => setTimeout(done, 600));
          }
          await captureTo(capture, wantsSettings ? settingsWindow : widget);
          app.exit(0);
        } catch (error) {
          // GUI 앱이라 콘솔이 없다 — 사유를 파일로 남긴다. 안 그러면 종료코드만 남는다.
          try { await writeFile(`${capture}.err.txt`, String(error?.stack ?? error), 'utf8'); } catch {}
          app.exit(1);
        }
      }, wantsSettings ? 4000 : 2500);
    });
  }

  /**
   * `--answer <번호> [--answer-text <글자>]` — **지금 앞에 있는 물음에 답하고 끝낸다.**
   *
   * 검수용이다. 화면을 누르는 것과 **똑같은 길**(`answer`)로 가므로, 보내기 직전
   * 재확인도 그대로 걸린다 — 그 안전장치가 실전에서 도는지를 이걸로 잰다.
   *
   * **묶은 앱에서는 안 먹는다.** 승인 상자를 명령 한 줄로 통과시키는 도구가
   * 설치본에 실려 있으면, 이 앱이 막으려던 바로 그 일(보지 않고 승인)이 쉬워진다.
   * 소스에서 돌릴 때만 쓴다.
   */
  // `--cancel` — 앞에 있는 물음에서 물러난다. `--answer` 와 같은 자리, 같은 제약이다.
  if (process.argv.includes('--cancel')) {
    if (app.isPackaged) { app.exit(3); return; }
    setTimeout(async () => {
      const first = front(queue);
      if (!first) { app.exit(2); return; }
      const result = await cancel({ id: requestId(first), token: promptToken(first) });
      app.exit(result.cancelled ? 0 : 1);
    }, 2500);
    return;
  }

  const at = process.argv.indexOf('--answer');
  if (at > -1) {
    if (app.isPackaged) {
      app.exit(3);
      return;
    }
    const target = Number(process.argv[at + 1]);
    const ti = process.argv.indexOf('--answer-text');
    const text = ti > -1 ? process.argv[ti + 1] : null;
    // `--answer-delay <ms>` — 훑고 나서 보내기까지 기다리는 시간. **경합을 재려고**
    // 둔다: 그 사이에 터미널에서 먼저 답하면, 보내기 직전 재확인이 걸려야 한다.
    const di = process.argv.indexOf('--answer-delay');
    const delay = di > -1 ? Number(process.argv[di + 1]) : 2500;
    setTimeout(async () => {
      const first = front(queue);
      if (!first) { app.exit(2); return; }   // 답할 것이 없다
      const result = await answer({ id: requestId(first), token: promptToken(first), target, text });
      app.exit(result.sent ? 0 : 1);
    }, delay);
  }
});

/**
 * 바탕화면에 상주하는 물건이라 창을 닫는 것이 곧 끝내는 것이다.
 *
 * **숨긴 것은 닫힌 것이 아니다** — 트레이에서 숨기면 창은 살아 있으므로 이 이벤트가
 * 오지 않는다. 그래서 「숨겼더니 앱이 죽었다」 가 되지 않는다.
 */
app.on('window-all-closed', () => app.quit());

app.on('before-quit', (event) => {
  if (shutdownComplete) return;
  event.preventDefault();
  if (stopping) return;
  stopping = true;
  generation++;
  scanAbort?.abort();
  formTransitions.clear();
  signalWatcher?.stop();
  clearTimeout(timer);
  // 안 지우면 트레이에 **유령 아이콘**이 남는다 — 눌러도 아무 일이 없는 그것.
  if (tray && !tray.isDestroyed()) { tray.destroy(); tray = null; }
  void (async () => {
    await signalWatcher?.idle();
    await Promise.allSettled([...pendingActions]);
    await drainFiles();
    shutdownComplete = true;
    app.quit();
  })();
});
