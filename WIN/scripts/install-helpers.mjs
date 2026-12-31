const isOurs = (hook) => typeof hook?.command === 'string' && hook.command.includes('askbox-hook.sh');

export function needsDependencyInstall({ beforeManifest, afterManifest, beforeLock, afterLock, electronExists }) {
  return !electronExists || beforeManifest !== afterManifest || beforeLock !== afterLock;
}

export function mergeNotificationHook(data, command) {
  const copy = structuredClone(data);
  copy.hooks ??= {};
  if (typeof copy.hooks !== 'object' || Array.isArray(copy.hooks)) throw new TypeError('hooks 설정은 객체여야 합니다');
  copy.hooks.Notification ??= [];
  if (!Array.isArray(copy.hooks.Notification)) throw new TypeError('Notification 설정은 배열이어야 합니다');
  let placed = false;
  copy.hooks.Notification = copy.hooks.Notification
    .map((entry) => {
      if (!Array.isArray(entry?.hooks)) return entry;
      const owned = entry.hooks.some(isOurs);
      const retained = entry.hooks.filter((hook) => !isOurs(hook));
      if (owned && !placed) {
        placed = true;
        return { ...entry, hooks: [...retained, { type: 'command', command }] };
      }
      return { ...entry, hooks: retained };
    })
    .filter((entry) => !Array.isArray(entry?.hooks) || entry.hooks.length);
  if (!placed) copy.hooks.Notification.push({ matcher: '*', hooks: [{ type: 'command', command }] });
  return copy;
}

export function removeNotificationHook(data) {
  const copy = structuredClone(data);
  if (!Array.isArray(copy.hooks?.Notification)) return copy;
  const entries = copy.hooks.Notification
    .map((entry) => Array.isArray(entry?.hooks)
      ? { ...entry, hooks: entry.hooks.filter((hook) => !isOurs(hook)) }
      : entry)
    .filter((entry) => !Array.isArray(entry?.hooks) || entry.hooks.length);
  if (entries.length) copy.hooks.Notification = entries;
  else delete copy.hooks.Notification;
  return copy;
}

const bridgeEvents = [
  ['PermissionRequest', '*', 'PermissionRequest'],
  ['PreToolUse', 'AskUserQuestion', 'PreToolUse'],
];
const isBridgeOurs = (hook) => typeof hook?.command === 'string' && hook.command.includes('askbox-bridge.sh');

export function removeBridgeHooks(data) {
  const copy = structuredClone(data);
  for (const [event] of bridgeEvents) {
    if (!Array.isArray(copy.hooks?.[event])) continue;
    const entries = copy.hooks[event]
      .map((entry) => Array.isArray(entry?.hooks)
        ? { ...entry, hooks: entry.hooks.filter((hook) => !isBridgeOurs(hook)) }
        : entry)
      .filter((entry) => !Array.isArray(entry?.hooks) || entry.hooks.length);
    if (entries.length) copy.hooks[event] = entries;
    else delete copy.hooks[event];
  }
  return copy;
}

/** 알림만 등록하고 이전 버전의 대기형 훅을 제거한다. */
export function notificationOnlySettings(data, command) {
  return mergeNotificationHook(removeBridgeHooks(data), command);
}
