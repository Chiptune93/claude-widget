/**
 * 화면. **판정은 하나도 하지 않는다** — 받은 것을 그리고, 누른 것을 돌려보낸다.
 *
 * 여기서 프롬프트를 다시 해석하기 시작하면 그 순간 규칙이 세 벌이 된다
 * (맥 · 코어 · 화면). 고치는 사람이 어디를 고쳐야 할지 알 수 없게 된다.
 *
 * 구성은 맥 판 `MACs/Sources/Askbox/CardView.swift` 를 그대로 따른다.
 * **초점은 실행될 명령 한 줄이다** — 제목도 질문도 아니다. 사용자가 고르는 근거는
 * 그 줄뿐이라 크기·무게·여백을 전부 거기에 준다. 나머지는 의도적으로 강등한다.
 */

const root = document.getElementById('root');

/** 글자를 그대로 넣는다. 터미널에서 온 글자라 절대 HTML 로 해석하지 않는다. */
const el = (tag, className, value) => {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (value !== undefined && value !== null && value !== '') node.textContent = value;
  return node;
};

/** 지금 글자를 받고 있는 자리. **화면이 들고 있는다** — 보내면 카드가 통째로 사라진다. */
let typingInto = null;
let typed = '';
let current = null;
let localBusy = false;
let sendNotice = null;
let pendingChoice = null;
/** 여러 개를 고르는 문항에서 화면에서만 바꾼 체크. 물음이 바뀌면(`key`) 화면 상태로 다시 시작한다. */
let checkedDraft = null;

const payloadFor = (request) => ({ id: request.id, token: request.token });
async function sendResponse(request, action, extra = {}) {
  if (localBusy || request.inFlight) return;
  localBusy = true;
  pendingChoice = { ...payloadFor(request), target: extra.target ?? null };
  sendNotice = null;
  render(current);
  try {
    const result = await window.askbox[action]({ ...payloadFor(request), ...extra });
    sendNotice = result.sent || result.cancelled ? null
      : result.reason === 'changed' || result.reason === 'gone'
        ? '질문이 바뀌었습니다. 터미널에서 현재 화면을 확인하세요.'
        : result.reason === 'failed' || result.reason === 'unreadable'
          ? '전송하지 못했습니다. 터미널 연결과 권한을 확인하세요.'
          : '전송하지 못했습니다. 선택지를 확인하세요.';
  } catch {
    sendNotice = '전송하지 못했습니다. 터미널 연결과 권한을 확인하세요.';
  } finally {
    localBusy = false;
    render(current);
  }
}

// ── 어느 페인이 묻는가 ───────────────────────────────────────────────────────

/**
 * 페인이 열 개 넘게 도는 것이 전제라, **어디서 온 물음인지가 두 번째로 중요한
 * 정보**다. 이게 없으면 사용자는 맞는 답을 엉뚱한 세션에 준다.
 */
function renderOrigin(state) {
  const row = el('div', 'origin');
  row.append(el('span', 'origin__dot'));
  row.append(el('span', 'origin__place', state.request.place));
  if (state.request.isWorktree) row.append(el('span', 'chip', 'worktree'));
  // 여러 질문짜리 폼이면 몇 번째인지 말한다. 안 그러면 끝없이 이어지는
  // 별개의 물음으로 읽는다.
  if (state.request.form) row.append(el('span', 'chip', state.request.form));
  row.append(el('span', 'origin__gap'));
  if (state.behind > 0) row.append(el('span', 'origin__waiting', `+${state.behind} 대기`));
  row.append(el('span', 'origin__pane', state.request.paneId));
  return row;
}

// ── 초점 — 실행될 명령 ───────────────────────────────────────────────────────

/** 본문이 비면 질문이라도 보여준다 — 빈 상자를 내보내지 않는다. */
function bodyLines(request) {
  const lines = (request.body ?? '').split('\n').filter((l) => l.trim());
  return lines.length ? lines : [request.question];
}

function renderCommand(request) {
  const block = el('div', 'command');
  const inner = el('div', 'command__lines');
  bodyLines(request).forEach((line, index) => {
    inner.append(el('div', index === 0 ? 'command__hero' : 'command__rest', line));
  });
  if (request.hiddenLineCount > 0) {
    // 덜어냈다는 사실을 말한다. 말하지 않으면 «이게 전부» 로 읽힌다.
    inner.append(el('div', 'command__hidden',
      `도구 설명 ${request.hiddenLineCount}줄 생략 — 전문은 터미널에`));
  }
  block.append(inner);
  return block;
}

// ── 고르기 ───────────────────────────────────────────────────────────────────

function renderOptionRow(state, option) {
  const pending = pendingChoice?.id === state.request.id && pendingChoice?.token === state.request.token;
  const chosen = pending && pendingChoice.target === option.number;
  const highlighted = pending ? chosen : option.isSelected;
  const button = el('button', `option${highlighted ? ' option--selected' : ''}`);
  if (chosen) button.classList.add('option--pending');
  button.disabled = localBusy || state.request.inFlight;
  // **번호가 없으면 숫자를 보여주지 않는다** — 터미널에 없는 숫자를 만들어 보여 주면,
  // 눌러도 아무 일이 없는데 사용자는 눌러 본다.
  const badge = el('span', 'option__badge',
    state.request.isNumbered ? String(option.number) : (highlighted ? '❯' : '·'));
  button.append(badge);
  button.append(el('span', 'option__label',
    option.isTextInput ? '글자로 답하기…' : option.label));
  if (chosen) button.append(el('span', 'option__pending', '선택한 항목'));
  button.addEventListener('click', () => {
    if (option.isTextInput) {
      typed = '';
      typingInto = option;
      render(state);
      root.querySelector('.entry input')?.focus();
      return;
    }
    void sendResponse(state.request, 'answer', { target: option.number, text: null });
  });
  return button;
}

/**
 * 글자로 답하는 자리. 터미널에서는 커서를 그 줄에 올리고 바로 타이핑한다.
 * 여기서도 같은 일을 하되, 보내는 것은 **한 번에** 한다.
 */
function renderEntry(state, option) {
  const wrap = el('div', 'entry');
  const input = document.createElement('input');
  input.type = 'text';
  input.placeholder = '답을 쓰세요';
  input.spellcheck = false;
  input.value = typed;

  const row = el('div', 'entry__row');
  const back = el('button', 'linkish', '돌아가기');
  const send = el('button', 'send', '보내기');
  input.disabled = localBusy || state.request.inFlight;
  back.disabled = localBusy || state.request.inFlight;

  // **빈 답은 보내지 않는다.** 실수로 확정되면 되돌릴 방법이 없다.
  const sync = () => { send.disabled = !input.value.trim() || localBusy || state.request.inFlight; };
  sync();

  input.addEventListener('input', () => { typed = input.value; sync(); });
  const submit = () => {
    const value = input.value.trim();
    if (!value || localBusy || state.request.inFlight) return;
    void sendResponse(state.request, 'answer', { target: option.number, text: value });
  };
  input.addEventListener('keydown', (event) => {
    if (event.key === 'Enter') submit();
    if (event.key === 'Escape') { typingInto = null; typed = ''; render(state); }
  });
  back.addEventListener('click', () => { typingInto = null; typed = ''; render(state); });
  send.addEventListener('click', submit);

  row.append(back, send);
  wrap.append(input, row);
  return wrap;
}

/**
 * **여러 개를 고르는 문항.** 체크는 화면에서만 바꾸고 「다음」 · 「제출」 에서 한 번에 보낸다.
 *
 * 토글마다 보내지 않는다 — 번호 키 여러 개를 한 번에 보내면 사라지고(실측 2026-09-30),
 * 보낼 때마다 화면이 흔들린다. 보낼 키는 본체가 보내기 직전 화면으로 다시 계산한다.
 * `Chat about this` 같은 줄은 터미널에서 한다. 자유 입력은 이번 판에서 못 한다.
 * 맥 판 `CardView.checklist` 와 같다.
 */
function renderChecklist(state) {
  const request = state.request;
  const key = `${request.id}\u0000${request.token}`;
  if (checkedDraft?.key !== key) {
    checkedDraft = { key, numbers: new Set(request.options.filter((o) => o.isChecked).map((o) => o.number)) };
  }
  const checked = checkedDraft.numbers;
  const busy = localBusy || request.inFlight;
  const block = el('div', 'checklist');
  for (const option of request.options.filter((o) => o.isChecked !== null && o.isChecked !== undefined)) {
    if (option.isTextInput) {
      block.append(el('div', 'checklist__note', '글자 입력은 터미널에서 하세요'));
      continue;
    }
    const on = checked.has(option.number);
    const button = el('button', `option${on ? ' option--selected' : ''}`);
    button.disabled = busy;
    button.setAttribute('role', 'checkbox');
    button.setAttribute('aria-checked', on ? 'true' : 'false');
    button.append(el('span', 'option__badge', String(option.number)));
    button.append(el('span', `option__check${on ? ' option__check--on' : ''}`, on ? '✓' : ''));
    button.append(el('span', 'option__label', option.label));
    button.addEventListener('click', () => {
      const next = new Set(checked);
      if (next.has(option.number)) next.delete(option.number); else next.add(option.number);
      checkedDraft = { key, numbers: next };
      render(current);
    });
    block.append(button);
  }
  const row = el('div', 'entry__row checklist__row');
  row.append(el('span', 'checklist__count', checked.size ? `${checked.size}개 골랐습니다` : '고른 것이 없습니다'));
  const advance = el('button', 'send', request.multiSelect.advanceLabel === 'Submit' ? '제출' : '다음');
  advance.disabled = busy;
  advance.addEventListener('click', () => {
    void sendResponse(request, 'check', { checked: [...checked].sort((a, b) => a - b) });
  });
  row.append(advance);
  block.append(row);
  return block;
}

function renderOptions(state) {
  const block = el('div', 'options');
  // 제목 · 질문. 본문이 히어로를 가져갔으므로 이 둘은 한 줄로 강등한다.
  const meta = el('div', 'options__meta');
  if (state.request.title) meta.append(el('span', 'options__title', state.request.title));
  if (state.request.title && state.request.question) meta.append(el('span', 'options__sep', '·'));
  meta.append(el('span', 'options__question', state.request.question));
  block.append(meta);

  if (state.request.multiSelect) {
    block.append(renderChecklist(state));
  } else if (typingInto) {
    block.append(renderEntry(state, typingInto));
  } else {
    for (const option of state.request.options) block.append(renderOptionRow(state, option));
  }
  return block;
}

// ── 카드 ─────────────────────────────────────────────────────────────────────

function renderCard(state) {
  const card = el('div', 'card');
  // Leave space for the mascot even when it sits near the middle of the display.
  const availableHeight = window.screen?.availHeight ?? 900;
  card.style.maxHeight = `${Math.max(120, Math.min(600, availableHeight / 2 - 100))}px`;
  card.setAttribute('tabindex', '0');
  card.setAttribute('aria-label', '질문과 선택지');
  card.append(renderOrigin(state));
  card.append(el('div', 'rule'));
  card.append(renderCommand(state.request));
  card.append(el('div', 'rule'));
  card.append(renderOptions(state));
  if (state.request.canCancel && !typingInto) {
    const foot = el('div', 'card__foot');
    const cancel = el('button', 'linkish', state.request.cancelLabel ?? 'Esc  취소');
    cancel.disabled = localBusy || state.request.inFlight;
    cancel.addEventListener('click', () => { void sendResponse(state.request, 'cancel'); });
    foot.append(cancel);
    card.append(foot);
  }
  const notice = state.request.confirming ? '답변 확인 중…'
    : localBusy || state.request.inFlight ? '입력 전송 중…' : sendNotice ?? state.request.answerNotice;
  if (notice) {
    const status = el('div', 'card__status', notice);
    status.setAttribute('role', 'status');
    card.append(status);
  }
  return card;
}

/**
 * **자리를 비운 사이 지나간 것들.**
 *
 * 폴링은 앱이 떠 있을 때만 돈다. 꺼져 있던 구간은 훅이 남긴 기록이 유일한 단서고,
 * 그걸 안 읽으면 그 시간 동안 무엇이 막혀 있었는지 **영영 모른다** — 이 앱이 막으려는
 * 바로 그 일이다.
 */
function renderMissed(state) {
  const box = el('div', 'notice');
  const head = el('div', 'notice__head');
  head.append(el('span', 'origin__dot'));
  head.append(el('span', 'notice__title', state.missedSummary));
  const ok = el('button', 'notice__ok', '확인');
  ok.addEventListener('click', () => window.askbox.dismissMissed());
  head.append(el('span', 'row__gap'));
  head.append(ok);
  box.append(head);

  // **어디였는지까지 말한다** — 「3건」 만으로는 확인하러 갈 데를 모른다.
  for (const record of state.missed.slice(0, 4)) {
    const row = el('div', 'notice__row');
    row.append(el('span', 'notice__place', record.place));
    row.append(el('span', 'notice__pane', record.pane));
    box.append(row);
  }
  if (state.missed.length > 4) {
    box.append(el('div', 'notice__more', `외 ${state.missed.length - 4}건`));
  }
  return box;
}

/**
 * 터미널을 볼 수 없을 때. 맥 판 `BackendNoticeView` 와 **같은 뼈대**다 —
 * 점 · 제목 · 「확인」, 그 아래 고칠 방법.
 *
 * **치울 수 있어야 한다.** 못 치우면 안내가 카드를 영영 밀어내고, 그건 이 앱이
 * 하는 일을 가린다. 본체가 «나으면 잊는다» 를 지키므로 치워도 다시 고장 나면 뜬다.
 */
function renderTrouble(notice) {
  const box = el('div', 'trouble');
  const head = el('div', 'trouble__head');
  head.append(el('span', 'origin__dot'));
  head.append(el('span', 'trouble__title', notice.title));
  const ok = el('button', 'notice__ok', '확인');
  ok.addEventListener('click', () => window.askbox.dismissTrouble());
  head.append(el('span', 'row__gap'));
  head.append(ok);
  box.append(head);
  box.append(el('div', 'trouble__detail', notice.detail));
  return box;
}

function renderMascot(state) {
  const wrap = el('div', 'mascot');
  const img = document.createElement('img');
  const custom = state.gifs?.[state.state];
  img.src = custom ? `file:///${custom.replace(/\\/g, '/')}` : `../assets/mascots/${state.state}.gif`;
  img.alt = state.state;
  wrap.append(img);
  if (state.waiting > 1) wrap.append(el('span', 'mascot__badge', String(state.waiting)));
  return wrap;
}

// ── 트레이 그림 ──────────────────────────────────────────────────────────────

/**
 * **마스코트를 트레이 아이콘으로 바꿔 본체에 넘긴다.**
 *
 * Electron 의 `nativeImage` 는 **GIF 를 못 읽는다**(실측 2026-09-23: `isEmpty()` 가
 * 참이고 크기가 0×0). 그런데 트레이에 쓸 그림은 앱에 든 마스코트여야 하고, 사용자가
 * 고른 GIF 가 있으면 그것이어야 한다.
 *
 * 그래서 **화면이 바꿔 준다** — 크로미움은 GIF 를 읽을 수 있으니 캔버스에 한 번
 * 그려서 PNG 로 넘긴다. 디코더를 직접 쓰지 않아도 되고, 고른 그림이 그대로 따라간다.
 */
const TRAY_SIZE = 32;
let lastTrayKey = null;

function toTrayPng(src) {
  return new Promise((done) => {
    const img = new Image();
    img.onload = () => {
      const canvas = document.createElement('canvas');
      canvas.width = TRAY_SIZE;
      canvas.height = TRAY_SIZE;
      const ctx = canvas.getContext('2d');
      // 마스코트는 도트 그림이다 — 부드럽게 늘이면 뭉개진다.
      ctx.imageSmoothingEnabled = false;
      // 비율을 지켜 가운데 놓는다. 찌그러뜨리면 16px 에서 무엇인지 못 알아본다.
      const scale = Math.min(TRAY_SIZE / img.width, TRAY_SIZE / img.height);
      const w = Math.round(img.width * scale);
      const h = Math.round(img.height * scale);
      ctx.drawImage(img, Math.round((TRAY_SIZE - w) / 2), Math.round((TRAY_SIZE - h) / 2), w, h);
      done(canvas.toDataURL('image/png'));
    };
    img.onerror = () => done(null);
    img.src = src;
  });
}

const mascotSrc = (state, gifs) => {
  const custom = gifs?.[state];
  return custom ? `file:///${custom.replace(/\\/g, '/')}` : `../assets/mascots/${state}.gif`;
};

async function sendTrayIcons(state) {
  // 고른 그림이 바뀌었을 때만 다시 만든다 — 폴링마다 캔버스를 돌릴 일이 아니다.
  const key = JSON.stringify(state.gifs ?? {});
  if (key === lastTrayKey) return;
  lastTrayKey = key;

  const icons = {};
  for (const s of ['idle', 'asking', 'queued']) {
    const png = await toTrayPng(mascotSrc(s, state.gifs));
    if (png) icons[s] = png;
  }
  if (Object.keys(icons).length) window.askbox.trayIcons(icons);
}

/**
 * **카드가 뜨고 질 때의 움직임.** 맥 판 `WidgetBody` 의
 * `.animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.18), value: request?.id)` +
 * `.transition(.opacity.combined(with: .scale(scale: 0.97, anchor: …)))` 에 해당한다.
 *
 * **물음이 바뀔 때만 움직인다.** 폴링은 2초마다 도는데 그때마다 움직이면 카드가
 * 맥박처럼 뛴다 — 맥이 `value: request?.id` 로 건 것과 같은 조건이다.
 */
const ANIM_MS = 180;
let lastRequestId = null;
/** 사라지는 카드. **지우기 전에 한 번 스러지게 한다** — 안 그러면 툭 사라진다. */
let lastCardNode = null;

function render(state) {
  const sameQuestion = current?.request?.id === state.request?.id
    && current?.request?.token === state.request?.token;
  const scrollTop = sameQuestion ? lastCardNode?.scrollTop ?? 0 : 0;
  if (current?.request?.id !== state.request?.id || current?.request?.token !== state.request?.token) {
    typingInto = null;
    typed = '';
    sendNotice = null;
  }
  current = state;
  if (pendingChoice && (pendingChoice.id !== state.request?.id
      || pendingChoice.token !== state.request?.token)) {
    pendingChoice = null;
  }
  sendTrayIcons(state);
  // 카드가 사라졌으면 타이핑 상태도 같이 버린다 — 없는 물음에 글자를 보내게 된다.
  if (!state.request) { typingInto = null; typed = ''; }
  root.replaceChildren();
  // **놓인 자리에 따라 자라는 쪽이 바뀐다** — 맥 판 `WidgetBody` 와 같은 규칙이다.
  // 왼쪽 위에 둔 채 위로 자라면 카드가 화면 밖으로 나간다.
  const { growsUp = true, growsLeft = true } = state.placement ?? {};
  root.style.alignItems = growsLeft ? 'flex-end' : 'flex-start';

  // **말썽 → 지나간 것 → 카드 → 마스코트.** 맥 판 `WidgetRoot` 와 같은 차례다.
  const notices = [];
  if (state.trouble) notices.push(renderTrouble(state.trouble));
  if (state.missed?.length) notices.push(renderMissed(state));
  // **말썽이 있어도 카드를 지우지 않는다.** 본체도 못 붙었을 때 큐를 건드리지 않는데
  // (`refresh()`), 화면에서만 숨기면 답해야 할 물음이 사라진 것처럼 보인다.
  let card = null;
  const answering = state.request && (state.request.inFlight
    || (localBusy && pendingChoice?.id === state.request.id && pendingChoice?.token === state.request.token));
  if (answering) {
    const status = el('div', 'card__status', state.request.confirming ? '답변 확인 중…' : '입력 전송 중…');
    status.setAttribute('role', 'status');
    notices.push(status);
  }
  if (state.request && !answering) {
    card = renderCard(state);
    // 새 물음일 때만 들어오는 움직임을 준다(위 설명).
    if (state.request.id !== lastRequestId) card.classList.add('is-in');
    notices.push(card);
  }

  // 위로 자라면 카드가 먼저(위), 아래로 자라면 마스코트가 먼저 — 마스코트는 언제나
  // 자라지 않는 쪽 끝에 붙어 손 밑에 남는다.
  // **스러지는 카드는 자리를 지킨 채 사라진다.** 창을 먼저 줄이면 스러지는 중에
  // 잘려 나가므로, 다 스러진 **뒤에** 다시 재서 줄인다.
  let leaving = null;
  if (!state.request && lastCardNode) {
    leaving = lastCardNode;
    leaving.classList.remove('is-in');
    leaving.classList.add('is-out');
    notices.push(leaving);
  }

  // 위로 자라면 카드가 먼저(위), 아래로 자라면 마스코트가 먼저 — 마스코트는 언제나
  // 자라지 않는 쪽 끝에 붙어 손 밑에 남는다.
  // 움직임의 **기준점**도 자라는 쪽이다 — 맥의 `anchor:` 와 같다.
  root.style.setProperty('--grow-origin',
    `${growsUp ? 'bottom' : 'top'} ${growsLeft ? 'right' : 'left'}`);

  if (growsUp) { root.append(...notices); root.append(renderMascot(state)); }
  else { root.append(renderMascot(state)); root.append(...notices); }
  if (card) card.scrollTop = scrollTop;

  lastRequestId = state.request?.id ?? null;
  lastCardNode = card;

  const measure = () => window.askbox.resize(Math.ceil(root.getBoundingClientRect().height));
  measure();
  if (leaving) {
    // 다 스러지면 치우고 **다시 잰다** — 그제서야 창이 줄어든다.
    setTimeout(() => { leaving.remove(); measure(); }, ANIM_MS);
  }
}

// 우클릭하면 **메뉴**가 뜬다(설정… · 종료) — 맥 판 `contextMenu()` 와 같다.
// 곧바로 설정을 열면 위젯에서 끝낼 길이 없다.
document.addEventListener('contextmenu', (event) => {
  event.preventDefault();
  window.askbox.mascotMenu();
});

document.addEventListener('keydown', (event) => {
  if (event.key !== 'Escape' || !current?.request) return;
  if (document.activeElement?.tagName === 'INPUT') return;
  if (current.request.canCancel) void sendResponse(current.request, 'cancel');
});

window.askbox.onState((state) => {
  // 같은 관측으로 입력 DOM과 IME 조합을 다시 만들지 않는다.
  if (JSON.stringify(state) !== JSON.stringify(current)) render(state);
});
window.askbox.snapshot().then(render);
