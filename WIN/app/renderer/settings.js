/**
 * 설정 화면. **고른 것이 곧바로 파일에 남는다** — 「저장」 단추가 따로 없다.
 *
 * 구성은 맥 판 `MACs/Sources/Askbox/SettingsView.swift` 를 따른다. 범위를 잡는 것은
 * `src/settings.js` 이고 여기서 또 잡지 않는다 — 두 판정이 갈리면 손으로 고친 파일과
 * 화면이 서로 다른 값을 믿게 된다.
 */

const root = document.getElementById('root');
const STATES = [
  ['idle', '조용할 때'],
  ['asking', '묻고 있을 때'],
  ['queued', '여럿 기다릴 때'],
];

let settings = null;
let distributions = { status: 'loading', names: [] };
let discovering = false;

async function refreshDistributions() {
  if (discovering) return;
  discovering = true;
  distributions = { ...distributions, status: 'loading' };
  draw();
  try {
    distributions = await window.askbox.terminalDiscovery() ?? { status: 'failed', names: [] };
  } catch {
    distributions = { status: 'failed', names: [] };
  } finally {
    discovering = false;
    draw();
  }
}
let login = null;
let health = null;   // { installed, reachable, tmux, settingsPath }
let history = null;
let saveError = null;
let saveRevision = 0;

const el = (tag, className, value) => {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (value !== undefined && value !== null && value !== '') node.textContent = value;
  return node;
};

/** 섹션은 **선이 아니라 여백과 제목 위계**로 나눈다. */
function section(title, subtitle, ...children) {
  const box = el('section', 'sec');
  const head = el('div', 'sec__head');
  head.append(el('div', 'sec__title', title));
  head.append(el('div', 'sec__sub', subtitle));
  box.append(head);
  for (const c of children) if (c) box.append(c);
  return box;
}

const note = (text) => el('div', 'note', text);

function chip(text, tone) {
  const c = el('span', `chip${tone ? ` chip--${tone}` : ''}`, text);
  return c;
}

function button(title, { prominent = false, onClick } = {}) {
  const b = el('button', `sbtn${prominent ? ' sbtn--prominent' : ''}`, title);
  b.addEventListener('click', onClick);
  return b;
}

/** 값이 바뀌면 **바로** 저장하고, 돌아온 값으로 다시 그린다. */
async function commit(next) {
  const revision = ++saveRevision;
  settings = next;
  try {
    const saved = await window.askbox.saveSettings(next);
    if (revision !== saveRevision) return;
    settings = saved;
    saveError = null;
  } catch (error) {
    if (revision !== saveRevision) return;
    saveError = `설정을 저장하지 못했습니다. 폴더 권한을 확인하세요. ${String(error?.message ?? error)}`;
  }
  draw();
}

// ── 터미널 ───────────────────────────────────────────────────────────────────

/**
 * 맥은 터미널이 여럿이라 체크박스 목록이지만, 윈도우는 **WSL 안의 tmux 하나**다.
 * 그래도 같은 것을 말한다 — 무엇을 보고 있고, 지금 **붙는가**.
 */
function terminalSection() {
  const row = el('div', 'row');
  const ok = health?.reachable;
  row.append(el('span', `check${ok === false ? ' check--off' : ' check--on'}`, ok === false ? '' : '✓'));
  row.append(el('span', 'row__label', 'WSL 안의 tmux'));
  if (health === null) row.append(chip('재는 중'));
  else if (!health.installed) row.append(chip('미설치', 'muted'));
  else if (!health.reachable) row.append(chip('붙지 못함', 'waiting'));
  else if (health.tmux) row.append(chip(health.tmux));
  row.append(el('span', 'row__gap'));
  // 맥은 백엔드마다 포커스 성질이 다르지만 여기는 하나뿐이라 그대로 적는다.
  row.append(el('span', 'row__meta', '포커스 유지'));

  const field = el('div', 'field');
  const label = el('label', null, '배포판');
  label.htmlFor = 'terminal-distro';
  field.append(label);
  const input = document.createElement('select');
  input.id = 'terminal-distro';
  const option = (value, title) => {
    const node = el('option', null, title);
    node.value = value;
    return node;
  };
  input.append(option('', 'WSL 기본 배포판'));
  for (const name of distributions.names) input.append(option(name, name));
  const selected = settings.distro ?? '';
  if (selected && !distributions.names.includes(selected)) {
    const suffix = distributions.status === 'ready' ? '설치 목록에 없음' : '설치 확인 전';
    input.append(option(selected, `${selected} (${suffix})`));
  }
  input.value = selected;
  input.addEventListener('change', () => commit({ ...settings, distro: input.value }));
  field.append(input);
  const refresh = button('설치 목록 새로고침', { onClick: refreshDistributions });
  refresh.disabled = discovering;
  field.append(refresh);
  const status = distributions.status === 'loading' ? '설치된 WSL 배포판을 확인하고 있습니다.'
    : distributions.status === 'failed' ? '설치 목록을 확인하지 못했습니다. WSL 설치 상태를 확인한 뒤 새로고침하세요.'
      : distributions.names.length === 0 ? '설치된 WSL 배포판이 없습니다.'
        : '설치된 WSL 배포판에서 선택하세요. 질문 감지에는 해당 배포판의 tmux가 필요합니다.';
  const statusNote = note(status);
  statusNote.setAttribute('role', 'status');
  field.append(statusNote);

  const observed = health?.lastObservedAt
    ? `마지막 정상 관측 ${new Date(health.lastObservedAt).toLocaleTimeString()} · 마지막 스캔 ${health.lastScanMs ?? '-'}ms`
    : '정상 관측 기록이 없습니다';
  // 붙지 못했으면 **왜 그런지와 할 일**을 여기서도 말한다 — 위젯 안내는 확인하면 사라진다.
  const why = health?.trouble ? el('div', 'note note--trouble', health.trouble.detail) : null;
  why?.setAttribute('role', 'status');
  return section('터미널', '여기를 훑습니다', row, why, field, note(observed));
}

// ── GIF ──────────────────────────────────────────────────────────────────────

/**
 * 미리보기는 **실제로 보일 모습**이어야 한다 — 위젯에서 투명하게 나오므로 여기서도
 * 바둑판 위에 얹는다. 불투명한 바탕에 넣으면 그 바탕이 곧 배경이라
 * 「투명하게 나온다」 를 확인할 수 없다.
 */
function preview(src) {
  const box = el('div', 'preview');
  const img = document.createElement('img');
  img.src = src;
  img.alt = '';
  box.append(img);
  return box;
}

function gifRow(state, title) {
  const chosen = settings.gifs?.[state] ?? null;
  const row = el('div', 'gifrow');

  row.append(el('span', 'gifrow__name', title));
  row.append(preview(chosen ? `file:///${chosen.replace(/\\/g, '/')}` : `../assets/mascots/${state}.gif`));

  const label = el('span', `gifrow__path${chosen ? '' : ' gifrow__path--default'}`,
    chosen ? chosen.split(/[\\/]/).pop() : '기본 그림 (앱에 포함)');
  label.title = chosen ?? '';
  row.append(label);

  row.append(button(chosen ? '바꾸기' : '고르기', {
    prominent: !chosen,
    onClick: async () => {
      const picked = await window.askbox.pickGif();
      if (picked) commit({ ...settings, gifs: { ...settings.gifs, [state]: picked } });
    },
  }));

  // **자리를 비워 둔다.** 조건부로 나타났다 사라지면 행마다 폭이 달라져 목록이 흔들린다.
  const slot = el('span', 'gifrow__slot');
  if (chosen) {
    slot.append(button('기본으로', {
      onClick: () => {
        const gifs = { ...settings.gifs };
        delete gifs[state];
        commit({ ...settings, gifs });
      },
    }));
  }
  row.append(slot);
  return row;
}

function gifSection() {
  const list = el('div', 'giflist');
  for (const [state, title] of STATES) list.append(gifRow(state, title));
  return section('GIF', '상태마다 다른 그림을 쓸 수 있습니다', list,
    note('고르지 않으면 앱에 포함된 기본 그림을 씁니다. 트레이 아이콘도 같은 그림을 씁니다.'));
}

// ── 확인 주기 ────────────────────────────────────────────────────────────────

function pollSection() {
  const row = el('div', 'slider');
  row.append(el('span', 'slider__end', '0.5초'));
  const input = document.createElement('input');
  input.type = 'range';
  input.min = '0.5';
  input.max = '10';
  input.step = '0.5';
  input.value = String(settings.pollInterval);
  const value = el('span', 'slider__value', `${Number(settings.pollInterval).toFixed(1)}초`);
  // 끄는 동안은 숫자만 따라오고, 놓을 때 저장한다 — 끄는 내내 파일을 쓰지 않는다.
  input.addEventListener('input', () => { value.textContent = `${Number(input.value).toFixed(1)}초`; });
  input.addEventListener('change', () => commit({ ...settings, pollInterval: Number(input.value) }));
  row.append(input);
  row.append(el('span', 'slider__end', '10초'));
  row.append(value);

  return section('대기 질문 확인 주기', '표시 중인 질문을 다시 확인하는 간격 · 전체 확인은 15초', row,
    note('짧을수록 빨리 잡지만 그만큼 자주 프로세스를 띄웁니다.'));
}

// ── 로그인 항목 ──────────────────────────────────────────────────────────────

/**
 * **실패를 삼키지 않는다** — 토글만 돌아오고 아무 말이 없으면 사용자는 켜진 줄 안다.
 * 그래서 화면은 «시킨 값» 이 아니라 **«되돌아온 값»** 을 그린다.
 */
function loginSection() {
  const row = el('div', 'row');
  const box = document.createElement('input');
  box.type = 'checkbox';
  box.checked = !!login?.enabled;
  box.disabled = !login?.supported;
  box.addEventListener('change', async () => {
    login = await window.askbox.setLoginItem(box.checked);
    draw();
  });
  const wrap = el('label', 'toggle');
  wrap.append(box);
  wrap.append(el('span', null, login === null ? '확인 중' : login.enabled ? '켜짐' : '꺼짐'));
  row.append(wrap);

  const summary = login === null ? '자동 실행 상태 확인 중' : login?.supported
    ? (login.enabled ? '로그인하면 저절로 뜹니다' : '지금은 저절로 뜨지 않습니다')
    : '켤 수 없습니다';
  // **안내와 실패를 다르게 그린다.** 「소스에서 돌고 있습니다」 는 알아 둘 것이지
  // 잘못된 것이 아니다 — 경고색으로 칠하면 켜 놓고도 뭔가 틀린 줄 안다.
  return section('로그인 시 자동 실행', summary, row,
    login?.error ? el('div', 'warn', login.error) : null,
    login?.note ? el('div', 'note', login.note) : null);
}

// ── 최근 기록 ────────────────────────────────────────────────────────────────

const KIND_TITLES = { asked: '물음', answered: '응답 전송', cancelled: '취소 전송', failed: '전송 실패', changed: '대상 변경', missed: '놓침', idle: '대기' };

/** `MM/DD HH:mm` — 맥과 같은 모양. */
function stamp(seconds) {
  const d = new Date(seconds * 1000);
  const two = (n) => String(n).padStart(2, '0');
  return `${two(d.getMonth() + 1)}/${two(d.getDate())} ${two(d.getHours())}:${two(d.getMinutes())}`;
}

function historyRow(entry) {
  const row = el('div', 'hrow');
  row.append(el('span', `hrow__kind${entry.kind === 'missed' ? ' hrow__kind--missed' : ''}`,
    KIND_TITLES[entry.kind] ?? entry.kind));
  const place = el('span', 'hrow__place', entry.place);
  place.title = entry.pane;
  row.append(place);
  // 고른 것이 있으면 그것을, 없으면(취소·놓침) 무엇을 물었는지를 보여 준다.
  row.append(el('span', `hrow__what${entry.choice ? '' : ' hrow__what--dim'}`,
    entry.choice ?? entry.question));
  row.append(el('span', 'hrow__at', stamp(entry.at)));
  return row;
}

/**
 * **승인은 되돌리기 어려운 행위다.** 무엇을 언제 골랐는지 되짚을 수 없으면 위젯은
 * 편하지만 무책임한 도구가 된다.
 */
function historySection() {
  const body = history?.length
    ? (() => {
      const list = el('div', 'hlist');
      for (const entry of history) list.append(historyRow(entry));
      return list;
    })()
    : note('아직 기록이 없습니다.');

  const foot = el('div', 'hfoot');
  foot.append(button('전체 기록 보기', { onClick: () => window.askbox.revealHistory() }));

  return section('최근 기록', '위젯에서 답한 것과 취소한 것', body, foot);
}

// ── 바닥 ─────────────────────────────────────────────────────────────────────

/** 성격이 다른 마지막 블록이라 **여기만 선을 긋는다.** */
function footer() {
  const box = el('div', 'foot');
  box.append(el('div', 'rule'));
  const row = el('div', 'foot__row');
  const left = el('div', 'foot__left');
  left.append(el('div', 'foot__label', '설정 파일'));
  const path = el('div', 'foot__path', health?.settingsPath ?? '');
  path.title = health?.settingsPath ?? '';
  left.append(path);
  row.append(left);
  row.append(button('탐색기에서 보기', { onClick: () => window.askbox.revealSettings() }));
  box.append(row);
  return box;
}

function diagnosticsSection() {
  const d = health?.diagnostics;
  const controls = el('div', 'row');
  controls.append(button('진단 새로고침', { onClick: async () => {
    try { health = await window.askbox.health(); draw(); }
    catch { saveError = '진단 정보를 읽지 못했습니다'; draw(); }
  } }));
  controls.append(button('위치 초기화', { onClick: async () => {
    try { if (!await window.askbox.resetPosition()) saveError = '위치를 초기화하지 못했습니다'; }
    catch { saveError = '위치를 초기화하지 못했습니다'; }
    draw();
  } }));
  const when = (value) => value ? new Date(value).toLocaleString() : '아직 수신하지 않음';
  return section('실행 진단', '현재 실행 중인 앱과 알림 수신 상태',
    note(d ? `버전 ${d.version} · ${d.build === '소스 실행' || d.build === '빌드 시각 미기록' ? d.build : `빌드 ${when(d.build)}`}` : '실행 정보 확인 중'),
    note(`디렉터리 감시: ${d?.watcher ?? '확인 중'}${d?.watcherError ? ` (${d.watcherError})` : ''}`),
    note(`마지막 알림 수신: ${when(d?.lastSignalAt)}`),
    !d?.lastSignalAt ? note('수신 기록이 없다는 사실만으로 훅 연결 여부를 판단할 수 없습니다.') : null,
    note(`터미널 연결: ${d?.terminalConnected == null ? '확인 전' : d.terminalConnected ? '연결됨' : '연결되지 않음'}`),
    note(d?.lastFailure ? `최근 실패: ${d.lastFailure.code} · ${when(d.lastFailure.at)}` : '최근 실패 기록 없음'),
    note(d?.lastScanMs != null ? `마지막 스캔 ${d.lastScanMs}ms · 프로세스 ${d.lastProcessCount}회` : '스캔 계측 없음'),
    controls);
}

// ── 그리기 ───────────────────────────────────────────────────────────────────

function draw() {
  if (!settings) return;
  root.replaceChildren();
  if (saveError) root.append(el('div', 'warn', saveError));
  root.append(terminalSection());
  root.append(diagnosticsSection());
  root.append(gifSection());
  root.append(pollSection());
  root.append(loginSection());
  root.append(historySection());
  root.append(footer());
}

async function load() {
  settings = await window.askbox.settings();
  draw();
  void refreshDistributions();
  // **본문에서 바로 재지 않는다** — `wsl.exe` 를 부르는 일이라 그리는 도중에 재면
  // 설정 창이 처음 열릴 때 눈에 보이게 멈칫한다. 뒤에서 한 번 재서 채운다.
  [login, health, history] = await Promise.all([window.askbox.loginItem(), window.askbox.health(), window.askbox.history()]);
  draw();
}

load();
