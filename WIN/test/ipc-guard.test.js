import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fromWindow, validAnswerPayload, validCancelPayload } from '../src/ipc-guard.js';

test('IPC는 해당 창의 메인 프레임만 허용한다', () => {
  const mainFrame = {};
  const webContents = { mainFrame };
  const win = { webContents, isDestroyed: () => false };
  assert.equal(fromWindow({ sender: webContents, senderFrame: mainFrame }, win), true);
  assert.equal(fromWindow({ sender: webContents, senderFrame: {} }, win), false);
  assert.equal(fromWindow({ sender: {}, senderFrame: mainFrame }, win), false);
  assert.equal(fromWindow({ sender: webContents, senderFrame: mainFrame }, null), false);
});

test('응답 IPC는 토큰·정수 선택지·입력 길이를 확인한다', () => {
  const good = { id: 'wsl:%1', token: 'abc', target: 1, text: null };
  assert.equal(validAnswerPayload(good), true);
  assert.equal(validAnswerPayload({ ...good, target: 1.5 }), false);
  assert.equal(validAnswerPayload({ ...good, token: null }), false);
  assert.equal(validAnswerPayload({ ...good, text: 'x'.repeat(20001) }), false);
  assert.equal(validCancelPayload({ id: good.id, token: good.token }), true);
  assert.equal(validCancelPayload({ id: good.id }), false);
});
