import test from 'node:test';
import assert from 'node:assert/strict';
import { FormTransitions, isIntermediateForm } from '../src/form-transition.js';
import { createQueue, observe, items, requestId } from '../src/ask-queue.js';
import { applyCaptureResult } from '../src/notification-scan.js';
const request = (question = '색상?', pane = '%1', submit = false) => ({ backend: 'wsl', pane: { id: pane }, prompt: {
  question, title: '', body: '', form: { total: 2, answeredCount: question === '색상?' ? 0 : 1, isSubmitStage: submit },
  isNumbered: true, canCancel: true, options: [{ number: 1, label: '첫째', isTextInput: false }],
} });
const result = (requests = []) => ({ reachable: true, requests, scannedPaneIds: ['%1'], failedPaneIds: [] });
test('답변 후 다음 문항을 받으면 확인을 끝내고 순서를 유지한다', () => {
  const first = request(); const other = request('다른 질문', '%2');
  let queue = observe(createQueue(), [first, other], 0);
  const transitions = new FormTransitions(); transitions.begin(first, 0);
  queue = applyCaptureResult(queue, transitions.protect(queue, result([first]), 100));
  assert.deepEqual(items(queue).map(requestId), [requestId(first), requestId(other)]);
  assert.equal(transitions.blocks(first, 100), true);
  queue = applyCaptureResult(queue, transitions.protect(queue, result([request('크기?')]), 200));
  assert.equal(items(queue)[0].prompt.question, '크기?');
  assert.equal(transitions.blocks(items(queue)[0], 200), false);
  assert.equal(queue.resolvedAt.size, 0);
});
test('같은 질문 재관측은 잠금 유지하고2초 후 빈 화면은 제거한다', () => {
  const first = request(); const queue = observe(createQueue(), [first], 0);
  const transitions = new FormTransitions(); transitions.begin(first, 0);
  transitions.protect(queue, result([first]), 300);
  assert.equal(transitions.blocks(first, 300), true);
  const after = applyCaptureResult(queue, transitions.protect(queue, result(), 2000));
  assert.equal(items(after).length, 0);
  assert.equal(transitions.blocks(first, 2000), false);
});
test('후속 캡처 예약은 유한하며 stop/reset 뒤 남지 않는다', () => {
  const transitions = new FormTransitions(); transitions.begin(request(), 0);
  let captures = 0;
  for (let time = 0; time <= 3000; time += 10) captures += transitions.due(time).panes.length;
  assert.ok(captures > 1 && captures <= 8);
  assert.equal(transitions.deadline(), Infinity);
  transitions.begin(request(), 4000); transitions.clear();
  assert.equal(transitions.deadline(), Infinity);
  assert.deepEqual(transitions.due(5000).panes, []);
});
test('일반 승인·폼 제출은 전환 보존 대상이 아니다', () => {
  assert.equal(isIntermediateForm(request()), true);
  assert.equal(isIntermediateForm(request('제출?', '%1', true)), false);
  assert.equal(isIntermediateForm({ ...request(), prompt: { ...request().prompt, form: null } }), false);
});
test('전송 완료 직전 빈 프레임도 유지하되 이미 나타난 다음 문항은 덮지 않는다', () => {
  const first = request(); const transitions = new FormTransitions();
  const queue = observe(createQueue(), [first], 0);
  const empty = transitions.protect(queue, result(), 100, [first]);
  assert.equal(empty.requests[0].prompt.question, '색상?');
  const next = transitions.protect(queue, result([request('크기?')]), 100, [first]);
  assert.equal(next.requests.length, 1);
  assert.equal(next.requests[0].prompt.question, '크기?');
});
test('다른 페인 부분 관측과 캡처 실패는 전환을 해제하지 않는다', () => {
  const first = request(); const queue = observe(createQueue(), [first], 0);
  const transitions = new FormTransitions(); transitions.begin(first, 0);
  transitions.protect(queue, { ...result(), scannedPaneIds: ['%2'] }, 100);
  transitions.protect(queue, { ...result(), failedPaneIds: ['%1'] }, 200);
  assert.equal(transitions.blocks(first, 200), true);
  assert.equal(transitions.expire(1999), false);
  assert.equal(transitions.expire(2000), true);
});

test('일반 질문과 최종 제출도 숨기는 동안 확인하고 미확정이면 복원 사유를 남긴다', () => {
  for (const first of [request('제출?', '%1', true), { ...request(), prompt: { ...request().prompt, form: null } }]) {
    const transitions = new FormTransitions();
    const queue = observe(createQueue(), [first], 0);
    transitions.begin(first, 0);
    assert.equal(transitions.blocks(first, 100), true);
    transitions.protect(queue, result([first]), 300);
    transitions.due(2000);
    assert.equal(transitions.blocks(first, 2000), false);
    assert.match(transitions.notice(first), /확정을 확인하지 못했습니다/);
    transitions.begin(first, 2100);
    assert.equal(transitions.notice(first), null);
  }
});
test('전송 완료 후 성공한 빈 캡처는 답변 확인으로 처리한다', () => {
  const first = request(); const transitions = new FormTransitions();
  const queue = observe(createQueue(), [first], 0);
  transitions.begin(first, 0);
  const after = applyCaptureResult(queue, transitions.protect(queue, result(), 100));
  assert.equal(items(after).length, 0);
  assert.equal(transitions.blocks(first, 100), false);
  assert.equal(transitions.notice(first), null);
});

test('전송 완료 전 시작한 캡처의 늦은 빈 응답은 확정으로 취급하지 않는다', () => {
  const first = request(); const transitions = new FormTransitions();
  const queue = observe(createQueue(), [first], 0);
  transitions.begin(first, 100);
  const after = applyCaptureResult(queue, transitions.protect(queue, result(), 200, [], 50));
  assert.equal(items(after).length, 1);
  assert.equal(transitions.blocks(first, 200), true);
  transitions.expire(2200);
  const late = applyCaptureResult(queue, transitions.protect(queue, result(), 2300, [], 50));
  assert.equal(items(late).length, 1);
  assert.match(transitions.notice(first), /확정을 확인하지 못했습니다/);
});
