/**
 * **화면에서 «지금 묻고 있는 것»을 읽어내는 규칙.**
 *
 * macOS 판(`../MACs/Sources/AskCore/PromptParse.swift`)과 같은 규칙이다. 픽스처도 같은
 * 실물을 쓴다 — 읽는 대상이 Claude Code 의 화면이라 플랫폼이 달라도 모양은 같다.
 *
 * 여기 있는 조건들은 전부 **실측으로 얻은 것**이다. 하나씩 줄이면 그때 겪은 사고가
 * 그대로 돌아온다.
 */

import { findFormProgress, choosingMany, sameSteps } from './form-progress.js';

/** 상자의 위·아래 테두리 — 실선으로만 이뤄진 줄. */
function isRule(line) {
  const text = line.trim();
  return text.length >= 10 && [...text].every((c) => c === '─');
}

/**
 * 상자 **안쪽**을 나누는 점선. 내용이 아니라 칸막이다.
 * 파일 쓰기 승인이 경로와 미리보기를 이것으로 가른다(실측).
 */
function isSeparator(line) {
  const text = line.trim();
  if (text.length < 10) return false;
  return [...text].every((c) => '╌┄┈╍━┅┉'.includes(c));
}

/**
 * 질문 폼의 **탭 바** — `←  ☐ 본문 처리  ✔ Submit  →` 같은 줄.
 * 어느 단계에 있는지 보여주는 장치지 이 물음의 제목이 아니다.
 */
function isFormChrome(line) {
  const text = line.trim();
  if (!text.includes('☐') && !text.includes('✔')) return false;
  return text.startsWith('←') || text.endsWith('→');
}

/**
 * 판단 근거가 아니라 **도구 설명서**가 시작되는 자리.
 * MCP 프롬프트는 무엇을 실행하는지 뒤에 그 도구 설명을 길게 붙인다(실측: 7줄 중 5줄).
 */
function isDocumentation(line) {
  return ['About the ', 'Ask rule ', '/permissions'].some((m) => line.startsWith(m));
}

/**
 * 선택지 덩어리 바로 뒤에 **기다리는 동안에만 뜨는 바닥글**이 있고,
 * **그 아래로는 아무것도 없는가.**
 *
 * 기다리는 프롬프트는 화면 맨 아래를 차지한다. 밑에 무언가 더 그려져 있다면 그건
 * 지금 묻고 있는 것이 아니라 지나간 화면이거나 **남이 옮겨 적은 것**이다.
 *
 * 거리만으로는 못 갈랐다(실측 2026-09-22): 에이전트가 신뢰 확인 창을 그대로
 * 인용하자 커서·형제·빈 줄·바닥글이 실물과 같은 간격으로 들어맞았다.
 * 실물 6장은 예외 없이 바닥글 뒤 내용이 0줄이다.
 */
const FOOTER_WINDOW = 4;
function hasFooter(lines, end) {
  const upper = Math.min(lines.length, end + FOOTER_WINDOW);
  let footer = -1;
  for (let i = end; i < upper; i += 1) {
    if (lines[i].includes('Esc to cancel')) { footer = i; break; }
  }
  if (footer < 0) return false;
  return !lines.slice(footer + 1).some((l) => l.trim());
}

// Windows claude.exe는 터미널에 따라 ASCII 커서를 그린다.
const hasCursor = (text) => /^[❯>]/.test(text);

/** 커서로 시작하되 번호가 붙지 않은 줄. */
function isCursorLine(line) {
  const text = line.trim();
  if (!hasCursor(text) || parseOption(line)) return false;
  return text.slice(1).trim().length > 0;
}

/** 커서 줄에서 **글자가 시작하는 열**. 형제 줄은 같은 열에서 시작한다. */
function textColumn(line) {
  const marker = line.search(/[❯>]/);
  if (marker < 0) return null;
  let i = marker + 1;
  while (i < line.length && line[i] === ' ') i += 1;
  return i < line.length ? i : null;
}

const isSibling = (line, column) =>
  line.trim().length > 0 && line.length - line.replace(/^ +/, '').length === column;

/** 본문 왼쪽의 `│` 세로줄은 장식이다 — 내용만 남긴다. */
function stripGutter(line) {
  return line.startsWith('│') ? line.slice(1).trim() : line;
}

/** `❯ 1. Yes` · `  1. Yes` — 앞의 `❯` 는 커서다. */
function parseOption(line) {
  let text = line.trim();
  let isSelected = false;
  if (hasCursor(text)) {
    isSelected = true;
    text = text.slice(1).replace(/^ +/, '');
  }
  const match = /^(\d{1,2})\. (.+)$/.exec(text);
  if (!match) return null;
  let label = match[2].trim();
  // **여러 개를 고르는 문항은 선택지 앞에 `[ ]` · `[✔]` 를 그린다**(실측 2026-09-30).
  // 표시는 라벨에서 떼어 `isChecked` 로 둔다 — 라벨에 남기면 체크할 때마다 같은 물음이
  // 다른 물음으로 보인다. 체크박스가 아니면 `null`.
  let isChecked = null;
  for (const [box, state] of [['[ ] ', false], ['[✔] ', true]]) {
    if (label.startsWith(box)) { isChecked = state; label = label.slice(box.length).trim(); }
  }
  if (!label) return null;
  // **«Type something.» 은 고르는 자리가 아니라 글자를 받는 자리다.**
  // 커서를 올리고 치면 라벨 자리에 바로 들어간다 — 즉 이미 친 뒤에는 보통 선택지로
  // 보인다(실측). 그건 문제가 아니다. 카드는 보내고 다시 읽을 뿐이다.
  // 여러 개를 고르는 문항에서는 마침표 없이 `[ ] Type something` 이다(실측).
  const isTextInput = label === 'Type something.' || (isChecked !== null && label === 'Type something');
  return { number: Number(match[1]), label, isSelected, isTextInput, isChecked };
}

/**
 * `     Next` · `❯    Submit` — 여러 개를 고르는 문항의 **넘어가기 줄**.
 * 번호가 없어서 숫자로는 못 간다. 번호 키는 체크를 토글할 뿐이고, 이 줄로 커서를 옮겨
 * Enter 를 쳐야 다음 문항(질문이 하나면 제출 검토)으로 간다(실측 2026-09-30).
 */
function parseAdvance(line) {
  let text = line.trim();
  const cursor = hasCursor(text);
  if (cursor) text = text.slice(1).trim();
  return text === 'Next' || text === 'Submit' ? { advanceLabel: text, cursorOnAdvance: cursor } : null;
}

/**
 * 1번부터 이어지는 선택지들. 빈 줄이 나오면 끝이다.
 *
 * **번호 없는 들여쓴 줄은 앞 선택지의 이어짐이다** — 좁은 페인에서 긴 라벨이 접힌다.
 * **구분선은 건너뛴다** — 라벨에 붙이면 «4. Type something. ────…» 이 되고,
 * 거기서 끊으면 그 아래 선택지를 통째로 잃는다(실측: 질문 폼의 5번).
 */
function readOptions(lines, start) {
  const options = [];
  let multiSelect = null;
  let index = start;
  while (index < lines.length) {
    const line = lines[index];
    if (!line.trim()) break;
    if (isRule(line) || isSeparator(line)) {
      index += 1;
      continue;
    }
    const parsed = parseOption(line);
    if (parsed) {
      if (parsed.number !== options.length + 1) break;
      options.push(parsed);
    } else if (options.length && options[options.length - 1].isChecked !== null && parseAdvance(line)) {
      // 체크박스 다음의 `Next` · `Submit` 은 라벨의 이어짐이 아니라 넘어가기 줄이다.
      multiSelect = parseAdvance(line);
    } else if (options.length) {
      const last = options[options.length - 1];
      options[options.length - 1] = { ...last, label: `${last.label} ${line.trim()}` };
    } else {
      break;
    }
    index += 1;
  }
  return { options, end: index, multiSelect };
}

/** 상자 위 테두리부터 질문 직전까지에서 제목과 본문을 가른다. */
function readHeader(lines, questionIndex) {
  let ruleIndex = -1;
  for (let i = questionIndex - 1; i >= 0; i -= 1) {
    if (isRule(lines[i])) { ruleIndex = i; break; }
  }

  // **테두리가 안 보이면 위쪽이 잘린 것이다.**
  // 낮은 페인에서는 상자 윗부분이 화면 밖으로 밀려 나간다(실측 60×14). 그때 아무 줄이나
  // 제목으로 삼으면 없는 제목을 지어내는 셈이다. 대신 들여쓴 줄만 본문으로 살린다 —
  // 제목·안내문은 한 칸, 명령·설명 블록은 세 칸이라 **두 칸**에서 갈린다.
  if (ruleIndex < 0) {
    const body = lines
      .slice(Math.max(0, questionIndex - 12), questionIndex)
      .filter((l) => l.startsWith('  ') || l.startsWith('\t'))
      .map((l) => stripGutter(l.trim()))
      .filter((l) => l && !l.startsWith('Tip:'));
    return { title: '', body: body.join('\n'), hidden: 0, hasRule: false };
  }

  const content = lines
    .slice(ruleIndex + 1, questionIndex)
    .filter((l) => !isSeparator(l) && !isFormChrome(l))
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith('Tip:'));

  if (!content.length) return { title: '', body: '', hidden: 0, hasRule: true };
  const rest = content.slice(1).map(stripGutter);
  const keepCount = rest.findIndex(isDocumentation);
  const keep = keepCount < 0 ? rest : rest.slice(0, keepCount);
  return {
    title: content[0],
    body: keep.join('\n'),
    hidden: rest.length - keep.length,
    hasRule: true,
  };
}

/**
 * 화면 한 장에서 프롬프트를 읽는다. 없으면 `null`.
 *
 * **없는 것을 있다고 하지 않는 것이 이 파서의 절반이다.** 조건을 느슨하게 뒀더니
 * 에이전트가 쓴 산문의 번호 목록을 승인 요청으로 읽어, 사용자가 지울 수 없는 카드가
 * 계속 떴다(실측 2026-09-21).
 */
export function parsePrompt(screen) {
  const lines = screen.split('\n');
  const prompt = parseNumbered(lines) ?? parseUnnumbered(lines);
  if (!prompt) return null;
  const form = findFormProgress(screen);
  return { ...prompt, form: prompt.multiSelect ? choosingMany(form) : form };
}

/** 번호 있는 선택지 — 승인 상자·도구 사용·질문 폼. */
function parseNumbered(lines) {

  // 선택지 덩어리를 **뒤에서부터** 찾는다 — 지금 묻고 있는 것은 언제나 마지막이다.
  let start = -1;
  for (let i = lines.length - 1; i >= 0; i -= 1) {
    const option = parseOption(lines[i]);
    if (option && option.number === 1) { start = i; break; }
  }
  if (start < 0) return null;

  const { options, end, multiSelect } = readOptions(lines, start);
  if (options.length < 2) return null;

  // **커서가 없으면 프롬프트가 아니다.** claude 는 기다리는 동안 반드시 한 선택지에
  // `❯` 또는 `>` 를 그린다. 이게 없으면 그냥 화면에 찍힌 번호 목록이다.
  // 여러 개를 고르는 문항에서는 커서가 번호 없는 넘어가기 줄에 있을 수 있다(실측).
  if (!options.some((o) => o.isSelected) && !multiSelect?.cursorOnAdvance) return null;

  // 질문은 선택지 바로 위 **한 줄**. 빈 줄까지 거슬러 올라가 잇던 때는 파일 쓰기
  // 승인에서 제목·경로·미리보기가 통째로 질문에 딸려 들어왔다(실측).
  let questionIndex = -1;
  for (let i = start - 1; i >= 0; i -= 1) {
    if (lines[i].trim() && !isRule(lines[i]) && !isSeparator(lines[i])) { questionIndex = i; break; }
  }
  if (questionIndex < 0) return null;
  const question = stripGutter(lines[questionIndex].trim());
  if (!question) return null;

  const header = readHeader(lines, questionIndex);

  // 두 번째 표식 — 기다리는 동안에만 뜨는 바닥글, 또는 상자의 구분선.
  // 하나만으로는 약하다: 구분선은 산문에도 나온다(실측).
  const canCancel = hasFooter(lines, end);
  if (!canCancel && !header.hasRule) return null;

  return {
    title: header.title,
    question,
    body: header.body,
    options,
    canCancel,
    hiddenLineCount: header.hidden,
    isNumbered: true,
    multiSelect,
  };
}

/**
 * **번호 없는 선택지.** 새 폴더에서 뜨는 신뢰 확인 창이 그렇다:
 *
 * ```
 *  ❯ No, exit
 *    Yes, I trust this folder
 *
 *  Enter to confirm · Esc to cancel
 * ```
 *
 * 조건을 좁게 잡는다. claude 의 **입력창도 `❯` 로 시작**해서, 느슨하게 두면
 * 사용자가 친 글이 선택지가 된다.
 */
function parseUnnumbered(lines) {
  let cursor = -1;
  for (let i = lines.length - 1; i >= 0; i -= 1) {
    if (isCursorLine(lines[i])) { cursor = i; break; }
  }
  if (cursor < 0) return null;
  const column = textColumn(lines[cursor]);
  if (column === null) return null;

  let start = cursor;
  while (start > 0 && isSibling(lines[start - 1], column)) start -= 1;
  let end = cursor;
  while (end + 1 < lines.length && isSibling(lines[end + 1], column)) end += 1;
  if (end <= start) return null;

  const options = [];
  for (let i = start; i <= end; i += 1) {
    const text = lines[i].trim();
    const label = hasCursor(text) ? text.slice(1).trim() : text;
    if (!label) return null;
    options.push({ number: options.length + 1, label, isSelected: i === cursor, isTextInput: false, isChecked: null });
  }
  if (options.length < 2) return null;
  if (!hasFooter(lines, end + 1)) return null;

  let questionIndex = -1;
  for (let i = start - 1; i >= 0; i -= 1) {
    if (lines[i].trim() && !isRule(lines[i]) && !isSeparator(lines[i])) { questionIndex = i; break; }
  }
  if (questionIndex < 0) return null;

  const header = readHeader(lines, questionIndex);
  return {
    title: header.title,
    question: stripGutter(lines[questionIndex].trim()),
    body: header.body,
    options,
    canCancel: true,
    hiddenLineCount: header.hidden,
    isNumbered: false,
    multiSelect: null,
  };
}

/**
 * **지금 화면에 떠 있는 것이 내가 보여 준 그 물음인가.**
 *
 * 카드가 뜬 뒤 사용자가 터미널에서 먼저 답할 수 있다. 그때 카드를 누르면 키는
 * 다음 프롬프트에 꽂힌다 — 보지도 않은 것을 승인하게 된다.
 * 커서 위치는 비교하지 않는다. 화살표로 옮겼을 뿐이면 같은 물음이다.
 */
/** 폼 비교. 둘 다 여러 개를 고르는 문항이면 탭 구성만 본다 — 체크하면 `☒` 가 되지만 같은 물음이다. */
function sameForm(a, b) {
  if (a.multiSelect && b.multiSelect && a.form && b.form) return sameSteps(a.form, b.form);
  return JSON.stringify(a.form ?? null) === JSON.stringify(b.form ?? null);
}

export function isSameQuestion(a, b) {
  if (a.title !== b.title || a.question !== b.question || a.body !== b.body
    || a.isNumbered !== b.isNumbered || a.canCancel !== b.canCancel
    || !sameForm(a, b)
    // 체크 상태와 커서는 비교하지 않는다 — 보낼 키는 그때의 화면으로 다시 계산한다.
    || (a.multiSelect?.advanceLabel ?? null) !== (b.multiSelect?.advanceLabel ?? null)) return false;
  if (a.options.length !== b.options.length) return false;
  return a.options.every((o, i) => o.number === b.options[i].number
    && o.label === b.options[i].label && o.isTextInput === b.options[i].isTextInput);
}

/**
 * **어떤 선택지든 고를 수 있는 키 묶음.**
 *
 * 9 이하는 숫자 한 글자(승인 상자와 질문 폼 양쪽에서 먹는 것이 실측됨).
 * 10 이상은 한 글자로 못 고르므로 커서를 옮겨서 고른다(`Down` 3회에 1번→4번 실측).
 * 예전에는 10 이상이면 아무것도 안 보내 **죽은 단추**였다.
 */
export function keystrokesToSelect(target, current, numbered = true) {
  if (!Number.isInteger(target) || target < 1) return null;
  if (!Number.isInteger(current) || current < 1) return null;
  // **번호가 없으면 숫자로 못 고른다.** 화면에 숫자가 없으므로 그 키는 아무 일도
  // 안 하거나 글자로 찍힌다 — 커서를 옮기는 길뿐이다.
  if (numbered && target <= 9) return [String(target)];
  const delta = target - current;
  const move = new Array(Math.abs(delta)).fill(delta > 0 ? 'Down' : 'Up');
  return [...move, 'Enter'];
}

/**
 * **글자를 보내는 키 묶음** — 자리로 옮기고, 치고, 확정한다.
 *
 * 사용자가 친 글자는 `{ literal }` 로 싸서 돌려준다. 키 이름과 섞이면
 * 누가 답으로 「Enter」 라고 썼을 때 그게 글자가 아니라 키로 나간다.
 *
 * 빈 글자는 보내지 않는다. 실수로 빈 답이 확정되면 되돌릴 방법이 없다.
 */
export function keystrokesToType(text, target, current, numbered = true) {
  const trimmed = (text ?? '').trim();
  if (!trimmed) return null;
  const move = keystrokesToSelect(target, current, numbered);
  if (!move) return null;
  // 커서만 옮기고 **확정은 글자를 친 뒤에** 한다.
  return [...move.filter((k) => k !== 'Enter'), { literal: trimmed }, 'Enter'];
}

/**
 * **여러 개를 고르는 문항에 답하는 키 묶음** — 체크를 맞추고 넘어간다.
 *
 * `checked` 는 체크돼 있어야 할 번호들이다. 지금 화면과 **다른 것만** 토글한다 —
 * 사용자가 터미널에서 이미 바꿔 놨을 수 있어서, 늘 보내기 직전 화면으로 계산한다.
 *
 * 순서(실측 2026-09-30):
 * 1. 커서가 넘어가기 줄에 있으면 `Up` 으로 선택지에 올린다 — 거기서는 번호 키가 먹지 않는다.
 * 2. 달라진 번호를 누른다. 번호 키는 체크만 토글하고 커서를 옮기지 않는다.
 * 3. 마지막 체크박스 아래의 넘어가기 줄까지 `Down` 으로 내려가 `Enter`.
 *
 * 자유 입력은 건드리지 않는다. 커서가 체크박스가 아닌 줄에 있거나 번호가 10 이상이면
 * `null` — 조용히 틀린 키를 보내지 않는다. 맥 판 `PromptParse.keystrokes(check:in:)` 과 같다.
 */
export function keystrokesToCheck(prompt, checked) {
  if (!prompt?.multiSelect) return null;
  const boxes = prompt.options.filter((o) => o.isChecked !== null && o.isChecked !== undefined);
  if (!boxes.length) return null;
  const last = boxes[boxes.length - 1].number;
  const want = new Set(checked);
  const keys = [];
  let cursor;
  if (prompt.multiSelect.cursorOnAdvance) {
    keys.push('Up');
    cursor = last;
  } else {
    const selected = prompt.options.find((o) => o.isSelected);
    if (!selected || selected.isChecked === null || selected.isChecked === undefined) return null;
    cursor = selected.number;
  }
  for (const option of boxes) {
    if (option.isTextInput || want.has(option.number) === option.isChecked) continue;
    if (option.number > 9) return null;
    keys.push(String(option.number));
  }
  return [...keys, ...new Array(last - cursor + 1).fill('Down'), 'Enter'];
}

export const cancelKeystrokes = () => ['Escape'];
