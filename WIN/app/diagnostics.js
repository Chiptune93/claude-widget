/** 진단에는 질문 원문·도구 입력·프로세스 인자를 포함하지 않는다. */
export function runtimeDiagnostics({ version, packaged, buildInfo, watcher, lastSignalAt,
  terminalConnected, lastFailure, lastScanMs, lastProcessCount }) {
  const date = typeof buildInfo?.builtAt === 'string' ? Date.parse(buildInfo.builtAt) : NaN;
  const failure = watcher?.lastError && watcher?.lastErrorAt > (lastFailure?.at ?? 0)
    ? { at: watcher.lastErrorAt, code: watcher.lastError } : lastFailure;
  return {
    version,
    build: !packaged ? '소스 실행' : Number.isFinite(date) ? new Date(date).toISOString() : '빌드 시각 미기록',
    watcher: watcher?.status ?? '중지',
    watcherError: watcher?.lastError ?? null,
    lastSignalAt: lastSignalAt ?? null,
    terminalConnected: terminalConnected ?? null,
    lastFailure: failure ? { at: failure.at, code: failure.code } : null,
    lastScanMs: lastScanMs ?? null,
    lastProcessCount: lastProcessCount ?? 0,
  };
}
