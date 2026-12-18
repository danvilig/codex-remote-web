import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const source = readFileSync(new URL('../../desktop/macos/App.swift', import.meta.url), 'utf8');
function block(from, through) {
  const a = source.indexOf(from), b = source.indexOf(through, a + from.length);
  assert(a >= 0 && b > a, `source boundary not found: ${from}`);
  return source.slice(a, b);
}
const window = block('    func createWindow()', '    func showSettings()');

test('the same WebKit view becomes the existing controller root at the current bounds and mask', () => {
  assert.match(window, /webView\.frame = window\.contentView!\.bounds; webView\.autoresizingMask = \[\.width, \.height\]/);
  assert.match(window, /let viewController = NSViewController\(\); viewController\.view = webView\s*window\.contentViewController = viewController; window\.center\(\)\s*webView\.load\(URLRequest\(url: desktopURL\)\)/);
  assert.equal((window.match(/WKWebView\(frame:/g) ?? []).length, 1);
  assert.doesNotMatch(window, /NSView\(frame:|addSubview\(|wantsLayer|takeSnapshot|evaluateJavaScript/);
});

test('initial load, WebKit delegates and restricted native document bridge retain stock behavior', () => {
  assert.match(window, /configuration\.websiteDataStore = \.nonPersistent\(\)/);
  assert.match(window, /configuration\.setURLSchemeHandler\(assets, forURLScheme: desktopURL\.scheme!\)/);
  assert.match(window, /controller\.addScriptMessageHandler\(self, contentWorld: \.page, name: "desktop"\)/);
  assert.match(window, /injectionTime: \.atDocumentStart, forMainFrameOnly: true/);
  assert.match(window, /webView\.navigationDelegate = self; webView\.uiDelegate = self/);
  assert.match(window, /styleMask: \[\.titled, \.closable, \.miniaturizable, \.resizable\], backing: \.buffered, defer: false/);
  assert.match(window, /window\.isReleasedWhenClosed = false; window\.delegate = self/);
  assert.match(source, /message\.webView === webView, message\.frameInfo\.isMainFrame, message\.frameInfo\.request\.url == desktopURL/);
  assert.equal((source.match(/webView\.load\(/g) ?? []).length, 1);
});

test('show, close, minimize and reopen reuse the same view with no new load or replacement renderer', () => {
  const reuse = block('    func showSettings()', '    func showError(');
  assert.match(reuse, /isMiniaturized \{ window\.deminiaturize\(nil\) \}/);
  assert.match(reuse, /window\.makeKeyAndOrderFront\(nil\)\s*NSApp\.activate\(ignoringOtherApps: true\)/);
  assert.match(reuse, /applicationShouldHandleReopen[^\n]+\{ showSettings\(\); return false \}/);
  assert.match(reuse, /windowShouldClose[^\n]+\{ sender\.orderOut\(nil\); return false \}/);
  assert.doesNotMatch(reuse, /webView\.load|createWindow\(|WKWebView\(|NSWorkspace\.shared\.open|Safari/);
});
