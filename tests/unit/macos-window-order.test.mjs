import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const app = readFileSync(new URL('../../desktop/macos/App.swift', import.meta.url), 'utf8');
function section(start, end) {
  const first = app.indexOf(start), last = app.indexOf(end, first + start.length);
  assert(first !== -1 && last > first, `missing Swift source boundary: ${start}`);
  return app.slice(first, last);
}

test('first bundled navigation is requested after presenting the already attached host, at only one source site', () => {
  const build = section('    func createWindow()', '    func showSettings()');
  const show = section('    func showSettings()', '    func applicationShouldHandleReopen(');
  assert.match(build, /container\.addSubview\(webView\)[\s\S]*window\.contentViewController = viewController/);
  assert.doesNotMatch(build, /webView\.load\(/);
  assert.match(show, /guard let window else \{ return \}[\s\S]*window\.makeKeyAndOrderFront\(nil\)[\s\S]*NSApp\.activate\(ignoringOtherApps: true\)[\s\S]*guard !initialNavigationRequested else \{ return \}[\s\S]*initialNavigationRequested = true[\s\S]*webView\.load\(URLRequest\(url: desktopURL\)\)/);
  assert.equal((app.match(/webView\.load\(/g) ?? []).length, 1);
  assert.equal((app.match(/initialNavigationRequested = /g) ?? []).length, 2);
});

test('close and minimize restore reuse the same show path without rebuilding or loading a second page', () => {
  const restore = section('    func applicationShouldHandleReopen(', '    func applicationWillTerminate(_ notification: Notification) {\n        if let statusItem');
  const show = section('    func showSettings()', '    func applicationShouldHandleReopen(');
  assert.match(restore, /\{ showSettings\(\); return false \}/);
  assert.match(restore, /windowShouldClose[^\n]*sender\.orderOut\(nil\); return false/);
  assert.match(show, /if window\.isMiniaturized \{ window\.deminiaturize\(nil\) \}/);
  assert.doesNotMatch(show + restore, /createWindow\(/);
});

test('tray, Settings menu, and startup workspace intent retain their existing routes', () => {
  const items = section('    @objc func settings()', '    @objc func about()');
  const startup = section('                createWindow();', '    func ensureAgent()');
  assert.match(items, /func settings\(\) \{ showSettings\(\) \}/);
  assert.match(items, /func preferences\(\) \{\s*showSettings\(\)\s*webView\.evaluateJavaScript\("document\.querySelector\('\[data-page=configuration\]'\)\?\.click\(\)"/);
  assert.match(startup, /createWindow\(\); createMenus\(\); showSettings\(\)[\s\S]*contains\("--open-workspace"\) \{ _ = try await perform\("openWorkspace", NSNull\(\)\) \}/);
  assert.doesNotMatch(items + startup, /webView\.load\(/);
});
