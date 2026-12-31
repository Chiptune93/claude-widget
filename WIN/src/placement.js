/**
 * **카드가 어느 쪽으로 자라는가.** 맥 판 `AskCore/Placement.swift` 의 자리다.
 *
 * 위젯은 사용자가 끌어서 옮길 수 있다. 자라는 방향이 고정이면 **화면 밖으로 자란다** —
 * 오른쪽 아래에 두라고 만든 것을 왼쪽 위로 끌면 카드가 화면 위로 넘어가 안 보인다.
 * 그래서 **화면의 가운데를 기준으로 넓은 쪽**으로 자라게 한다.
 *
 * ## 좌표계가 맥과 뒤집혀 있다 — 여기만 다르다
 *
 * 맥(AppKit)은 **y 가 위로** 자라서 `growsUp = mascot.midY < screen.midY` 다.
 * 윈도우(Electron `screen`/`getBounds`)는 **y 가 아래로** 자란다. 그래서 부등호가
 * 뒤집힌다 — `>` 다. 같은 규칙인데 부호만 다르므로, **여기 적어 두지 않으면
 * 한쪽을 베낄 때 반드시 틀린다.**
 */

const midX = (rect) => rect.x + rect.width / 2;
const midY = (rect) => rect.y + rect.height / 2;

/**
 * 놓인 자리로 방향을 정한다.
 *
 * @param {{x:number,y:number,width:number,height:number}} mascot 위젯 창
 * @param {{x:number,y:number,width:number,height:number}} screen 작업 영역
 * @returns {{growsLeft:boolean, growsUp:boolean}}
 */
export function placementFor(mascot, screen) {
  return {
    // 오른쪽 절반에 있으면 왼쪽으로 자란다.
    growsLeft: midX(mascot) > midX(screen),
    // **아래쪽 절반에 있으면 위로 자란다.** 맥과 부등호가 반대인 자리다(위 설명).
    growsUp: midY(mascot) > midY(screen),
  };
}

/**
 * 이 점을 품은 화면. 없으면 `null` — **모니터를 뗀 자리를 그대로 쓰면 창이 아무
 * 화면에도 없게 된다**(그러면 사용자는 앱이 안 뜬다고 본다). 맥과 같은 경고다.
 */
export function screenContaining(point, screens) {
  return screens.find((s) =>
    point.x >= s.x && point.x < s.x + s.width
    && point.y >= s.y && point.y < s.y + s.height) ?? null;
}

/** 기본값 — 오른쪽 아래. 창을 처음 놓는 자리와 같다. */
export const DEFAULT_PLACEMENT = { growsLeft: true, growsUp: true };
