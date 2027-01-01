import test from 'node:test';
import assert from 'node:assert/strict';
import { installationPaths, PRODUCT_NAME, DATA_NAME, APP_ID, shortcutMigrationScript } from '../scripts/branding.mjs';
import { readFileSync } from 'node:fs';
test('제품 이름과 새 설치 경로를 바꾸되 데이터와 앱 식별자는 유지한다', () => {
  assert.equal(PRODUCT_NAME, 'Askbox');
  assert.equal(DATA_NAME, 'Askbox');
  const paths = installationPaths('C:\\Users\\Tester\\AppData\\Local');
  assert.match(paths.executable, /Programs\\Askbox\\Askbox\.exe$/);
  assert.match(paths.legacyExecutable, /Programs\\claude-widget\\claude-widget\.exe$/);
  const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url)));
  assert.equal(pkg.build.productName, PRODUCT_NAME);
  assert.equal(pkg.build.appId, APP_ID);
});
test('기존 바로가기는 새 바로가기 존재와 실제 대상 일치 조건 뒤에만 정리한다', () => {
  const script = shortcutMigrationScript("C:\\O'Brien\\claude-widget.lnk", 'C:\\Askbox.lnk', ['C:\\claude-widget.exe']);
  assert.match(script, /O''Brien/);
  assert.match(script, /Test-Path -LiteralPath \$new/);
  assert.match(script, /-contains \$s.TargetPath/);
  assert.match(script, /Remove-Item -LiteralPath \$old/);
});
