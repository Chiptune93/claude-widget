import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('../app/renderer/renderer.js', import.meta.url), 'utf8');
class Element {
  constructor() {
    this.children = []; this.events = {}; this.style = { setProperty() {} };
    this.classList = { add: (name) => { this.className += ` ${name}`; }, remove() {} };
  }
  append(...children) { this.children.push(...children); }
  replaceChildren() { this.children = []; }
  addEventListener(name, callback) { this.events[name] = callback; }
  setAttribute(name, value) { this[name] = value; }
  getBoundingClientRect() { return { height: 500 }; }
  remove() {}
  querySelector() { return null; }
}
const all = (node) => [node, ...node.children.flatMap(all)];
const flush = () => new Promise((resolve) => setImmediate(resolve));
const initial = () => ({ state: 'asking', behind: 0, request: {
  id: 'wsl:%1', token: 'first', place: 'test', paneId: '%1', question: 'Choose?',
  isNumbered: true, inFlight: false, confirming: false,
  options: [{ number: 1, label: 'One', isSelected: true }, { number: 2, label: 'Two' }],
} });

test('긴 질문은 화면 높이 안에 제한하고 같은 질문의 스크롤 위치를 유지한다', async () => {
  const root = new Element(); let publish;
  const state = initial();
  vm.runInNewContext(source, {
    document: { getElementById: () => root, createElement: () => new Element(), addEventListener() {} },
    window: { screen: { availHeight: 768 }, askbox: {
      snapshot: async () => state, onState: (callback) => { publish = callback; },
      resize() {}, trayIcons() {},
    } }, Image: class {}, setTimeout,
  });
  await flush();
  const card = () => all(root).find((node) => node.className?.split(' ').includes('card'));
  assert.equal(card().style.maxHeight, '284px');
  card().scrollTop = 180;
  publish({ ...state, behind: 2 });
  assert.equal(card().scrollTop, 180);
  publish({ ...state, request: { ...state.request, token: 'next' } });
  assert.equal(card().scrollTop, 0);
});

test('선택 즉시 숨기고 확인 동안 유지하며 실패 시 선택을 복원한다', async () => {
  const root = new Element();
  let publish; let complete;
  const state = initial();
  vm.runInNewContext(source, {
    document: { getElementById: () => root, createElement: () => new Element(), addEventListener() {} },
    window: { askbox: {
      snapshot: async () => state, onState: (callback) => { publish = callback; },
      resize() {}, trayIcons() {}, answer: () => new Promise((resolve) => { complete = resolve; }),
    } }, Image: class {}, setTimeout,
  });
  await flush();
  const rows = () => all(root).filter((node) => node.className?.split(' ').includes('option'));
  const text = () => all(root).map((node) => node.textContent ?? '').join(' ');
  rows()[1].events.click();
  assert.equal(rows().length, 0);
  assert.match(text(), /입력 전송 중/);
  assert.equal(all(root).find((node) => node.className === 'card__status').role, 'status');
  publish({ ...state, request: { ...state.request, inFlight: true, confirming: true } });
  complete({ sent: true }); await flush();
  assert.equal(rows().length, 0);
  assert.match(text(), /답변 확인 중/);
  publish({ ...state, request: { ...state.request, answerNotice: '답변 확정을 확인하지 못했습니다.' } });
  assert.equal(rows().length, 2);
  assert.match(rows()[1].className, /option--pending/);
  assert.match(text(), /확정을 확인하지 못했습니다/);
  const next = { ...state, request: { ...state.request, token: 'second', question: 'Next?' } };
  publish(next);
  assert.doesNotMatch(text(), /선택한 항목|전송 중|확인 중/);
  assert.ok(rows().every((node) => !node.disabled));
  rows()[1].events.click();
  complete({ sent: false, reason: 'failed' }); await flush();
  assert.match(rows()[1].className, /option--pending/);
  assert.doesNotMatch(rows()[0].className, /option--selected/);
  assert.match(text(), /전송하지 못했습니다/);
});

test('글자 답변도 즉시 숨기고 전송 실패 시 입력 내용을 보존한다', async () => {
  const root = new Element(); let complete;
  const state = initial(); state.request.options[1].isTextInput = true;
  vm.runInNewContext(source, {
    document: { getElementById: () => root, createElement: () => new Element(), addEventListener() {} },
    window: { askbox: { snapshot: async () => state, onState() {}, resize() {}, trayIcons() {},
      answer: () => new Promise((resolve) => { complete = resolve; }),
    } }, Image: class {}, setTimeout,
  });
  await flush();
  all(root).filter((node) => node.className?.split(' ').includes('option'))[1].events.click();
  const input = all(root).find((node) => node.type === 'text');
  input.value = 'Keep my answer'; input.events.input();
  all(root).find((node) => node.className === 'send').events.click();
  assert.equal(all(root).some((node) => node.type === 'text'), false);
  complete({ sent: false, reason: 'failed' }); await flush();
  assert.equal(all(root).find((node) => node.type === 'text').value, 'Keep my answer');
});
