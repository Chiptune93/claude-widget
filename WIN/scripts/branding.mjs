import { win32 } from 'node:path';

export const PRODUCT_NAME = 'claude-widget';
export const LEGACY_NAME = 'Askbox';
export const DATA_NAME = 'Askbox';
export const APP_ID = 'io.github.chiptune93.askbox';
const quote = (value) => `'${String(value).replace(/'/g, "''")}'`;

/** 이름만 같은 타 앱 바로가기는 건드리지 않는다. */
export function shortcutMigrationScript(oldLink, newLink, expectedTargets) {
  return `$old=${quote(oldLink)};$new=${quote(newLink)};`
    + `if ((Test-Path -LiteralPath $old) -and (Test-Path -LiteralPath $new)) {`
    + `$s=(New-Object -ComObject WScript.Shell).CreateShortcut($old);`
    + `if (@(${expectedTargets.map(quote).join(',')}) -contains $s.TargetPath) {Remove-Item -LiteralPath $old -Force}}`;
}

export function installationPaths(localAppData) {
  const target = win32.join(localAppData, 'Programs', PRODUCT_NAME);
  const legacy = win32.join(localAppData, 'Programs', LEGACY_NAME);
  return { target, executable: win32.join(target, `${PRODUCT_NAME}.exe`), legacy,
    legacyExecutable: win32.join(legacy, `${LEGACY_NAME}.exe`) };
}
