/**
 * 무엇을 언제 했는가.
 *
 * **승인은 되돌리기 어려운 행위인데 되짚을 기록이 없었다.** 「아까 뭘 승인했지」 를
 * 확인할 방법이 없으면, 위젯은 편하지만 무책임한 도구가 된다.
 *
 * 맥 판 `MACs/Sources/AskCore/ActivityLog.swift` 와 **같은 규칙·같은 파일 형식**이다.
 * 한쪽만 고치면 두 판이 서로의 기록을 못 읽는다.
 */

/**
 * 한 건의 성격.
 *
 * `asked` 는 **맥도 정의만 해 두고 쓰지 않는다** — 물음이 뜬 것까지 남기면 답하지
 * 않고 지나간 것들로 기록이 뒤덮인다. `missed`·`idle` 은 훅이 남긴 기록에서 나오는데,
 * 윈도우 판은 훅 경로가 아직 없어 지금은 안 쓴다. 규칙은 두 판이 같아야 하므로
 * **이름은 그대로 둔다.**
 */
export const KIND_TITLES = Object.freeze({
  asked: '물음',
  answered: '답함',
  cancelled: '취소',
  failed: '전송 실패',
  changed: '대상 변경',
  missed: '놓침',
  idle: '대기',
});

/** 파일이 끝없이 자라지 않게. 8천 줄이면 넉넉히 몇 달치다. */
export const MAX_LINES = 8000;
/** 상한을 넘자마자 매번 다시 쓰지 않도록 둔 여유. 자를 일을 드물게 만든다. */
export const TRIM_SLACK = 1000;

/**
 * 한 건을 만든다. `at` 은 **초 단위 숫자**다 — 맥이 `secondsSince1970` 으로 쓰므로
 * 같은 파일을 두 판이 읽을 수 있어야 한다.
 */
export function makeEntry({ kind, pane, place, question, choice = null, choiceNumber = null, at = Date.now() / 1000 }) {
  return { at, kind, pane, place, question, choice, choiceNumber };
}

/**
 * **한 줄에 한 건.** 덧붙이기만 하면 되고, 중간이 깨져도 나머지는 살아남는다 —
 * 통째로 한 JSON 배열이면 한 줄이 깨질 때 전부를 잃는다.
 */
export function entryLine(entry) {
  try {
    // 줄바꿈이 값에 섞이면 한 줄 규칙이 깨진다. JSON 이 알아서 `\n` 으로 바꾼다.
    return JSON.stringify(entry);
  } catch {
    return '';
  }
}

/** 깨진 줄은 **그 줄만** 버린다. 하나 때문에 전부를 잃지 않는 것이 이 형식의 값이다. */
export function parseEntries(text) {
  const out = [];
  for (const raw of String(text ?? '').split('\n')) {
    const line = raw.trim();
    if (!line) continue;
    try {
      const entry = JSON.parse(line);
      if (entry && typeof entry === 'object' && typeof entry.at === 'number') out.push(entry);
    } catch {
      // 한 줄이 깨진 것뿐이다. 다음 줄로 간다.
    }
  }
  return out;
}

/** 최근 것이 앞. 화면에 보여 줄 만큼만. */
export function recent(entries, limit = 8) {
  return [...entries].sort((a, b) => b.at - a.at).slice(0, Math.max(0, limit));
}

/**
 * 잘라야 하는가. **넘자마자 자르지 않는다** — 매번 파일을 통째로 다시 쓰게 된다.
 */
export const needsTrim = (lineCount) => lineCount > MAX_LINES + TRIM_SLACK;

/** 뒤(최근)를 남기고 앞을 버린다. */
export const trimLines = (lines) => lines.slice(-MAX_LINES);
