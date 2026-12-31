/** 요청한 창의 메인 프레임만 권한이 있는 IPC를 보낼 수 있다. */
export const fromWindow = (event, win) => !!win && !win.isDestroyed()
  && event.sender === win.webContents && event.senderFrame === win.webContents.mainFrame;

export const validAnswerPayload = (payload) => !!payload && typeof payload.id === 'string'
  && typeof payload.token === 'string' && Number.isInteger(payload.target)
  && (payload.text === null || payload.text === undefined
    || (typeof payload.text === 'string' && payload.text.length <= 20000));

/**
 * 여러 개를 고르는 문항의 답. 체크돼 있어야 할 번호 목록 — 정수만, 겹침 없이, 개수 제한.
 * 화면이 보낼 수 있는 것보다 넓게 받지 않는다.
 */
export const validCheckPayload = (payload) => !!payload && typeof payload.id === 'string'
  && typeof payload.token === 'string' && Array.isArray(payload.checked)
  && payload.checked.length <= 20
  && payload.checked.every((n) => Number.isInteger(n) && n >= 1 && n <= 99)
  && new Set(payload.checked).size === payload.checked.length;

export const validCancelPayload = (payload) => !!payload && typeof payload.id === 'string'
  && typeof payload.token === 'string';
