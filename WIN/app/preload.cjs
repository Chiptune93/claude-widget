/**
 * 화면과 본체 사이의 **좁은 창구**.
 *
 * CommonJS 인 것은 의도다 — 샌드박스를 켠 채로 쓰려면 preload 가 CJS 여야 한다.
 * 화면에 Node 를 통째로 열어 주지 않는다: 여기 적힌 것 말고는 못 부른다.
 */

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('askbox', {
  /** 지금 상태를 한 번 받아온다(창이 막 떴을 때). */
  snapshot: () => ipcRenderer.invoke('askbox:snapshot'),
  /** 상태가 바뀔 때마다 불린다. */
  onState: (fn) => {
    const handler = (_event, state) => fn(state);
    ipcRenderer.on('askbox:state', handler);
    return () => ipcRenderer.off('askbox:state', handler);
  },
  /** 창 높이를 내용에 맞춘다. 남는 투명 자리는 그 아래 바탕화면을 가린다. */
  resize: (height) => ipcRenderer.send('askbox:resize', height),
  /** 마스코트를 PNG 로 바꿔 넘긴다 — `nativeImage` 가 GIF 를 못 읽어서다. */
  trayIcons: (icons) => ipcRenderer.send('askbox:tray-icons', icons),
  answer: (payload) => ipcRenderer.invoke('askbox:answer', payload),
  /** 여러 개를 고르는 문항 — 체크할 번호로 맞추고 넘어간다. */
  check: (payload) => ipcRenderer.invoke('askbox:check', payload),
  cancel: (payload) => ipcRenderer.invoke('askbox:cancel', payload),
  terminalDiscovery: () => ipcRenderer.invoke('askbox:terminal-discovery'),
  settings: () => ipcRenderer.invoke('askbox:settings'),
  saveSettings: (next) => ipcRenderer.invoke('askbox:save-settings', next),
  openSettings: () => ipcRenderer.invoke('askbox:open-settings'),
  /** 설정 화면이 「지금 붙는가」 를 묻는다. */
  health: () => ipcRenderer.invoke('askbox:health'),
  resetPosition: () => ipcRenderer.invoke('askbox:reset-position'),
  /** 그림 고르기 — 본체가 파일 대화상자를 연다. */
  pickGif: () => ipcRenderer.invoke('askbox:pick-gif'),
  revealSettings: () => ipcRenderer.invoke('askbox:reveal-settings'),
  /** 최근 기록 — 위젯에서 답한 것과 취소한 것. */
  history: () => ipcRenderer.invoke('askbox:history'),
  revealHistory: () => ipcRenderer.invoke('askbox:reveal-history'),
  /** 자리를 비운 사이 지나간 것 — 확인했다. */
  dismissMissed: () => ipcRenderer.invoke('askbox:dismiss-missed'),
  // 말썽 안내를 치운다. **나으면 본체가 기억을 지운다** — 다시 고장 나면 다시 뜬다.
  dismissTrouble: () => ipcRenderer.invoke('askbox:dismiss-trouble'),
  // 마스코트 우클릭 — 메뉴는 본체가 띄운다(맥과 같은 차림).
  mascotMenu: () => ipcRenderer.invoke('askbox:mascot-menu'),
  /** 로그인 항목 — 정본은 OS 다. 켜고 끈 뒤에도 돌아온 값을 그대로 그린다. */
  loginItem: () => ipcRenderer.invoke('askbox:login-item'),
  setLoginItem: (enabled) => ipcRenderer.invoke('askbox:set-login-item', enabled),
  quit: () => ipcRenderer.invoke('askbox:quit'),
});
