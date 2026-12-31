import { test } from 'node:test';
import assert from 'node:assert/strict';
import { promptToken } from '../src/request-token.js';

const request = {
  backend: 'wsl', pane: { id: '%1' },
  prompt: {
    title: '권한', question: '실행할까요?', body: 'git status', form: null,
    isNumbered: true, canCancel: true,
    options: [{ number: 1, label: '예', isSelected: true, isTextInput: false }],
  },
};

test('같은 페인의 새 명령은 표시된 카드의 토큰과 다르다', () => {
  const old = promptToken(request);
  assert.notEqual(promptToken({ ...request, prompt: { ...request.prompt, body: 'git push' } }), old);
  assert.equal(promptToken({ ...request, prompt: {
    ...request.prompt,
    options: [{ ...request.prompt.options[0], isSelected: false }],
  } }), old);
});
