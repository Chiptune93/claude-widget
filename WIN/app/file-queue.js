/** 같은 파일의 읽기·쓰기 순서를 보존한다. 실패한 작업도 다음 작업을 막지 않는다. */
const tails = new Map();
export function serialFile(path, operation) {
  const previous = tails.get(path) ?? Promise.resolve();
  const next = previous.catch(() => {}).then(operation);
  tails.set(path, next);
  const clear = () => { if (tails.get(path) === next) tails.delete(path); };
  next.then(clear, clear);
  return next;
}

export async function drainFiles() {
  while (tails.size) await Promise.allSettled([...tails.values()]);
}
