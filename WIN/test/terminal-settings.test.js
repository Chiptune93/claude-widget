import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';
const source = readFileSync(new URL('../app/renderer/settings.js', import.meta.url), 'utf8').replace(/\nload\(\);\s*$/, '');
class Element {
  constructor() { this.children = []; this.events = {}; }
  append(...children) { this.children.push(...children); }
  replaceChildren() { this.children = []; }
  addEventListener(name, fn) { this.events[name] = fn; }
  setAttribute(name, value) { this[name] = value; }
}
const all = (node) => [node, ...node.children.flatMap(all)];
function harness(detected) {
  const saved = [];
  const context = vm.createContext({ document: { getElementById: () => new Element(), createElement: () => new Element() },
    window: { askbox: { saveSettings: async (value) => { saved.push(value); return value; }, terminalDiscovery: async () => detected } },
  });
  vm.runInContext(source + '\ndraw = () => {}; globalThis.testUI = { set(value) { settings = value; }, section: terminalSection, refresh: refreshDistributions };', context);
  context.testUI.set({ distro: 'OldDistro' });
  return { ui: context.testUI, saved };
}
test('감지해도 설정을 바꾸지 않고 누락된 기존 배포판을 보존하며 선택 변경만 저장한다', async () => {
  const { ui, saved } = harness({ status: 'ready', names: ['Ubuntu', '개발'] });
  await ui.refresh();
  assert.equal(saved.length, 0);
  const nodes = all(ui.section());
  const input = nodes.find((node) => node.id === 'terminal-distro');
  assert.deepEqual(input.children.map((node) => node.value), ['', 'Ubuntu', '개발', 'OldDistro']);
  assert.equal(input.value, 'OldDistro');
  assert.match(input.children.at(-1).textContent, /설치 목록에 없음/);
  assert.equal(nodes.find((node) => node.htmlFor === input.id).textContent, '배포판');
  input.value = '개발'; await input.events.change();
  assert.equal(saved.length, 1);
  assert.equal(saved[0].distro, '개발');
});
test('로딩·미설치·실패 상태를 표시하고 기본 배포판 선택을 유지한다', async () => {
  for (const [detected, message] of [
    [{ status: 'ready', names: [] }, /설치된 WSL 배포판이 없습니다/],
    [{ status: 'failed', names: [] }, /설치 목록을 확인하지 못했습니다/],
  ]) {
    const { ui, saved } = harness(detected);
    ui.set({ distro: '' });
    assert.match(all(ui.section()).find((node) => node.role === 'status').textContent, /확인하고 있습니다/);
    await ui.refresh();
    assert.match(all(ui.section()).find((node) => node.role === 'status').textContent, message);
    assert.equal(all(ui.section()).find((node) => node.id === 'terminal-distro').value, '');
    assert.equal(saved.length, 0);
  }
});
