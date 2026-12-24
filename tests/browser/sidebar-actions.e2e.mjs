import assert from 'node:assert/strict';
import { createServer } from 'node:net';
import { mkdtempSync, rmSync, mkdirSync, writeFileSync } from 'node:fs';
import { delimiter, join, resolve } from 'node:path';
import { chromium } from 'playwright';
import { launchOptions } from '../helpers/browser-runtime.mjs';

const root = resolve(import.meta.dirname, '../..');
const fixture = mkdtempSync('/tmp/codex-workspace-ui-');
const codexHome=join(fixture,'.codex');mkdirSync(codexHome);
const port = await new Promise((resolvePort, reject) => { const probe = createServer(); probe.once('error', reject); probe.listen(0, '127.0.0.1', () => { const port = probe.address().port; probe.close(() => resolvePort(port)); }); });
const base = `http://127.0.0.1:${port}`;
const projectCwd = join(fixture, 'demo-project');
const server = Bun.spawn(['bun', 'run', 'src/server/index.ts'], { cwd: root, env: { ...process.env,  CODEX_WEBUI_APP_SERVER_MODE: 'isolated', CODEX_WEBUI_FIXTURE_SIDEBAR: '1', CODEX_WEBUI_FIXTURE_ARCHIVE_FAIL_ID: 'oldest-project-chat', HOST: '127.0.0.1', PORT: String(port), HOME:fixture, CODEX_HOME: codexHome, CODEX_WEBUI_CWD: projectCwd, CODEX_WEBUI_REVIEW_ROOT: fixture, CODEX_WEBUI_FIXTURE_PROJECT_HISTORY: projectCwd, CODEX_WEBUI_ENABLE_TERMINAL: 'false', CODEX_WEBUI_ENABLE_REVIEW_WRITE: 'false', PATH: `${join(root, 'tests/fixtures')}${delimiter}${process.env.PATH}` }, stdout: 'ignore', stderr: 'inherit' });
let browser;
const errors = [];
try {
  mkdirSync(join(fixture, 'demo-project', 'nested-folder'), { recursive: true });
  writeFileSync(join(fixture, 'demo-project', 'README.md'), '# Fixture project');
  for(let i=0;i<100;i++){if(await fetch(base).catch(()=>null))break;await Bun.sleep(50)}
  browser = await chromium.launch(launchOptions());
  const context = await browser.newContext({ hasTouch: true, viewport: { width: 1440, height: 1000 }, colorScheme: 'dark' });
  await context.addInitScript(() => {
    if (window !== window.top) return;
    if (!localStorage.getItem('codex-webui-locale')) localStorage.setItem('codex-webui-locale', 'en');
    localStorage.setItem('codex-remote-web-pins', JSON.stringify(['old-pin']));
  });
  const page = await context.newPage(); page.setDefaultTimeout(8000);
  page.on('pageerror', error => errors.push(error.message));
  page.on('response', response => { if (response.url().startsWith(base) && response.status() >= 400) errors.push(`${response.status()} ${response.url()}`); });
  await page.goto(base, { waitUntil: 'networkidle' });
  await page.waitForFunction(() => globalThis.__codexWebuiDebug?.state.threads.length >= 3);
  await page.locator('[data-section=pinned] [data-id="old-pin"]').waitFor();
  const refreshRecentWithoutOldPin = () => page.evaluate(() => {
    const recent = globalThis.__codexWebuiDebug.state.threads.filter(thread => thread.id !== 'old-pin');
    globalThis.__codexWebuiDebug.applyThreadSummaries(recent);
  });
  const action = name => page.getByRole('menuitem', {name, exact:true}).click();
  const project = page.locator('.workspace-project > summary').first();
  const cwd = await project.getAttribute('title');
  await project.locator('.project-group-options').click();
  const input = page.locator('#renameInput');
  await action('Rename project');
  await input.fill('Discard');
  await page.locator('#renameCancel').click();
  assert.equal(await project.getAttribute('title'), cwd);
  await project.locator('.project-group-options').click();
  await action('Rename project');
  await input.fill('Example');
  await input.press('Enter');
  await page.locator('.project-label').filter({hasText:'Example'}).first().waitFor();
  assert.equal(await project.locator('.project-label').textContent(), 'Example');
  await page.evaluate(() => { window.confirm = () => true; });
  await project.locator('.project-group-options').click();
  await action('Archive project chats');
  await page.locator('#toast').getByText('Archived 1 chats before an error. Retry to archive the remaining chats.').waitFor();
  await page.waitForFunction(() => !globalThis.__codexWebuiDebug.state.threads.some(thread => thread.id === 'older-project-chat'));
  await project.locator('.project-group-options').click();
  await action('Archive project chats');
  await page.locator('#toast').getByText('Project chats archived').waitFor();
  await page.waitForFunction(() => ['older-project-chat', 'oldest-project-chat'].every(id => !globalThis.__codexWebuiDebug.state.threads.some(thread => thread.id === id)));
  await page.evaluate(() => globalThis.__codexWebuiDebug.openSettings('data-controls'));
  await page.locator('#settingsArchiveList').getByText('older-project-chat').waitFor();
  await page.locator('#settingsArchiveList').getByText('oldest-project-chat').waitFor();
  const oldestArchive = page.locator('#settingsArchiveList .settings-row').filter({ has: page.getByText('oldest-project-chat', { exact: true }) });
  await oldestArchive.getByRole('button', { name: 'Unarchive' }).click();
  await page.locator('#settingsArchiveStatus').getByText('Chat restored').waitFor();
  await page.locator('#settingsArchiveList').getByText('oldest-project-chat').waitFor({ state: 'detached' });
  await page.evaluate(() => globalThis.__codexWebuiDebug.closeSettings());
  await project.locator('.project-group-options').click();
  await action('New chat in project');
  await page.waitForFunction(path => globalThis.__codexWebuiDebug.state.workspaceContext?.cwd === path, cwd);
  const options = page.locator('[data-section=recents] [data-id=thread-B] .thread-options');
  await context.grantPermissions(['clipboard-read','clipboard-write']);
  assert.equal(await page.locator('[data-section=recents] [data-id=thread-B] .thread-open').textContent(), '侧栏验收');
  assert.equal(await options.getAttribute('aria-expanded'), 'false');
  await options.tap();
  assert.equal(await options.getAttribute('aria-expanded'), 'true');
  await action('Copy thread ID');
  assert.equal(await options.getAttribute('aria-expanded'), 'false');
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), 'thread-B');
  await options.click();
  await action('Pin chat');
  await options.click();
  await action('Rename');
  await input.fill('New name');
  await page.locator('#renameDialog [value=save]').tap();
  await page.locator('[data-section=recents] .thread-open').filter({hasText:'New name'}).waitFor();
  await refreshRecentWithoutOldPin();
  await page.locator('[data-section=pinned] [data-id="old-pin"]').waitFor();
  await options.click();
  await action('Archive');
  await options.waitFor({state:'detached'});
  await refreshRecentWithoutOldPin();
  await page.locator('[data-section=pinned] [data-id="old-pin"]').waitFor();
  await page.reload({ waitUntil: 'networkidle' });
  await page.locator('[data-section=pinned] [data-id="old-pin"]').waitFor();
  await page.waitForFunction(() => !globalThis.__codexWebuiDebug?.state.threads.some(thread => thread.id === 'thread-B'));
  assert.equal(await options.count(), 0);
  assert.equal(await page.locator('[data-section=pinned] [data-id="thread-B"]').count(), 0);
  assert.equal(await project.locator('.project-label').textContent(), 'Example');
  await page.setViewportSize({ width: 390, height: 844 });
  await page.waitForFunction(() => document.documentElement.classList.contains('mobile-device'));
  await page.locator('#toggleSidebar[aria-expanded=false]').tap();
  for (const [trigger, label, actions] of [
    [project.locator('.project-group-options'), 'Project options', ['Rename project', 'New chat in project', 'Archive project chats', 'Remove project']],
    [page.locator('[data-section=recents] [data-id=thread-A] .thread-options'), 'Chat options', ['Copy thread ID', 'Rename', 'Archive', 'Pin chat']],
  ]) {
    await trigger.tap();
    const popup = page.getByRole('menu', {name: label, exact: true});
    assert.deepEqual(await popup.getByRole('menuitem').allTextContents(), actions);
    assert.equal(await popup.locator('svg, .icon-slot').count(), 0);
    await page.keyboard.press('Escape');
  }
  await page.locator('#projectsOptions').tap();
  for (const label of ['Organize sidebar', 'Sort chats by']) {
    const entry = page.getByRole('menuitem', {name: label, exact: true});
    assert.equal(await entry.locator('.icon-slot').count(), 1);
    assert.equal(await entry.getAttribute('aria-haspopup'), 'menu');
  }
  await page.getByRole('menuitem', {name: 'Organize sidebar', exact: true}).tap();
  assert.equal(await page.getByRole('menuitemradio', {name: 'By connection'}).locator('svg').count(), 0);
  assert.equal(await page.getByRole('menuitemradio', {name: 'In one list'}).locator('svg').count(), 0);
  assert.deepEqual(errors, []);
} finally {
  await browser?.close(); server.kill('SIGTERM'); await server.exited; rmSync(fixture, { recursive: true, force: true });
}
