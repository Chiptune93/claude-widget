/** 설치 목록만 조회한다. 배포판이나 그 안의 터미널을 시작하지 않는다. */
export async function discoverDistributions(run) {
  try {
    const result = await run({ executable: 'wsl.exe', arguments: ['--list', '--quiet'] },
      { timeoutMs: 3000, maxBytes: 65536 });
    if (!result.ok) return { status: 'failed', names: [] };
    const names = [...new Set(result.out.split(/\r?\n/).map((line) => line.trim())
      .filter((name) => name.length > 0 && name.length <= 256 && !/[\x00-\x1f\x7f]/.test(name)))];
    return { status: 'ready', names };
  } catch {
    return { status: 'failed', names: [] };
  }
}
