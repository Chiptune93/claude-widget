/**
 * 사용자가 고른 것들. **파일이 정본이다** — 앱을 다시 빌드하지 않고 바꾼다.
 */

export const WIDGET_STATES = ['idle', 'asking', 'queued'];

export const DEFAULTS = Object.freeze({
  /** 어느 WSL 배포판인가. 비우면 기본 배포판. */
  distro: '',
  /** 화면을 얼마나 자주 읽는가. */
  pollInterval: 2,
  /** 상태별 그림 경로. 비어 있으면 앱에 포함된 기본 그림. */
  gifs: {},
});

/**
 * 손으로 쓴 값이 들어오는 자리라 범위를 잡아 둔다 — `0` 이면 앱이 스스로를 멈춘다.
 * 위는 30초. 그보다 길면 「즉시」 라는 말이 거짓이 된다.
 */
export const clampInterval = (value) =>
  Math.min(Math.max(Number.isFinite(value) ? value : DEFAULTS.pollInterval, 0.5), 30);

/**
 * **빠진 열쇠는 기본값으로 채운다.** 설정 파일은 사람이 손으로 고치고, 앱은
 * 판올림되면서 열쇠가 는다. 하나 없다고 전체를 못 읽겠다고 하면, 사용자는
 * 자기 설정이 통째로 날아가는 것을 본다.
 */
export function parseSettings(text) {
  let raw;
  try {
    raw = JSON.parse(text);
  } catch {
    return { ...DEFAULTS, gifs: {} };
  }
  if (!raw || typeof raw !== 'object') return { ...DEFAULTS, gifs: {} };

  const gifs = {};
  if (raw.gifs && typeof raw.gifs === 'object') {
    for (const state of WIDGET_STATES) {
      const value = raw.gifs[state];
      if (typeof value === 'string' && value) gifs[state] = value;
    }
  }
  return {
    distro: typeof raw.distro === 'string' ? raw.distro : DEFAULTS.distro,
    pollInterval: clampInterval(raw.pollInterval),
    gifs,
  };
}

/** 빈 경로는 지정 안 함과 같다 — 빈 칸이 «있음» 으로 저장되지 않게. */
export function withGif(settings, state, path) {
  const gifs = { ...settings.gifs };
  if (path) gifs[state] = path;
  else delete gifs[state];
  return { ...settings, gifs };
}

/** 관측 결과에서 상태를 정한다. */
export const widgetState = (waiting) => (waiting === 0 ? 'idle' : waiting === 1 ? 'asking' : 'queued');
