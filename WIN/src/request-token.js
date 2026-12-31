import { createHash } from 'node:crypto';
import { requestId } from './ask-queue.js';

/** 화면에 표시한 승인 대상을 식별한다. 커서 위치만 제외한다. */
export function promptToken(request) {
  const { prompt } = request;
  return createHash('sha256').update(JSON.stringify({
    id: requestId(request),
    title: prompt.title,
    question: prompt.question,
    body: prompt.body,
    form: prompt.form,
    isNumbered: prompt.isNumbered,
    canCancel: prompt.canCancel,
    options: prompt.options.map(({ number, label, isTextInput }) => ({ number, label, isTextInput })),
  })).digest('hex');
}
