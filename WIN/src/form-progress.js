/**
 * **여러 질문을 담은 폼이 어디까지 왔는가.**
 *
 * macOS 판(`../MACs/Sources/AskCore/FormProgress.swift`)과 같은 규칙이다.
 * claude 의 질문 폼은 탭 바로 진행을 보여 준다 (실측 2026-09-22):
 *
 * ```
 * ←  ☐ 본문 처리  ☐ 3줄 구성  ✔ Submit  →     아직 둘 다 미답
 * ←  ☒ 색상 테마  ☐ 폰트 크기  ✔ Submit  →     하나 답함 — 지금 두 번째
 * ←  ☒ 색상 테마  ☒ 폰트 크기  ✔ Submit  →     다 답함 — 제출 화면
 *  ☐ 위젯 이름                                 질문이 하나면 화살표도 Submit 도 없다
 * ```
 *
 * 하나씩 답하면 **저절로 다음 질문으로 넘어가고** 마지막 뒤에는 제출 화면이 뜬다.
 * 동작 자체는 카드가 이미 따라가지만, 그 사실이 화면에 안 보이면 사용자는 **끝없이
 * 이어지는 별개의 물음**으로 읽는다. 그래서 몇 번째인지 함께 보여 준다.
 */

const MARKERS = '☐☒✔';

function summarize(steps) {
  const questions = steps.filter((s) => !s.isSubmit);
  const total = questions.length;
  const answeredCount = questions.filter((s) => s.isAnswered).length;
  const isSubmitStage = total > 0 && answeredCount === total;
  // **질문이 하나뿐이면 말하지 않는다** — 「1문항 중 1번째」 는 아무것도 알려 주지
  // 않으면서 자리만 차지한다.
  let label = null;
  if (total > 1) {
    label = isSubmitStage ? `제출 — ${total}문항 답함` : `${total}문항 중 ${answeredCount + 1}번째`;
  }
  return { steps, total, answeredCount, isSubmitStage, label };
}

/** 탭 바 한 줄에서 읽는다. 탭 바가 아니면 `null`. */
export function parseFormLine(line) {
  let text = line.trim();
  if (![...MARKERS].some((m) => text.includes(m))) return null;
  // 양 끝의 이동 화살표는 장치다.
  if (text.startsWith('←')) text = text.slice(1);
  if (text.endsWith('→')) text = text.slice(0, -1);

  // 탭 사이는 **두 칸 이상**으로 벌어져 있다 — 제목 안의 한 칸과 갈린다.
  const parts = text.split('  ').map((p) => p.trim()).filter(Boolean);

  const steps = [];
  for (const part of parts) {
    const marker = [...part][0];
    if (!MARKERS.includes(marker)) continue;
    steps.push({
      title: part.slice(marker.length).trim(),
      isAnswered: marker === '☒',
      isSubmit: marker === '✔',
    });
  }
  if (!steps.length) return null;
  return summarize(steps);
}

/**
 * **여러 개를 고르는 문항에서 읽은 탭 바.** 그런 문항은 체크하면 탭이 `☒` 가 되지만
 * 넘어가지 않는다(실측 2026-09-30) — 「답한 것 다음이 지금」 이라는 가정이 깨진다.
 * 몇 번째인지 화면 글자로는 알 수 없으므로 번호를 지어내지 않고, 제출 단계로도 보지 않는다
 * (진짜 제출 단계는 검토 화면뿐이다). 맥 판 `FormProgress.choosingManyAnswers()` 와 같다.
 */
export function choosingMany(form) {
  if (!form) return form;
  return {
    ...form,
    choosingMany: true,
    isSubmitStage: false,
    label: form.total > 1 ? `${form.total}문항 폼 — 여러 개 고르기` : null,
  };
}

/** 탭 구성만 같은가 — 답함 표시는 빼고. */
export function sameSteps(a, b) {
  if (!a || !b) return a === b;
  return JSON.stringify(a.steps.map((s) => [s.title, s.isSubmit]))
    === JSON.stringify(b.steps.map((s) => [s.title, s.isSubmit]));
}

/** 화면에서 탭 바를 찾는다. */
export function findFormProgress(screen) {
  for (const line of screen.split('\n')) {
    const found = parseFormLine(line);
    if (found) return found;
  }
  return null;
}
