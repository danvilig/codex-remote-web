import assert from 'node:assert/strict';
import { chromium } from 'playwright';
import { launchOptions } from '../helpers/browser-runtime.mjs';
import { isolatedWorkspace } from '../helpers/isolated-workspace.mjs';

const fixture = await isolatedWorkspace({ CODEX_WEBUI_FIXTURE_CONVERSATION_TOOLS: 'true' });
let browser;
try {
  browser = await chromium.launch(launchOptions());
  const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
  await page.goto(fixture.base);
  await page.waitForFunction(() => globalThis.__codexWebuiDebug?.state.connected);
  await page.evaluate(() => globalThis.__codexWebuiDebug.openThread('thread-A'));
  await page.locator('#conversation [data-turn-id]').first().waitFor();
  await page.evaluate(() => {
    const conversation = document.querySelector('#conversation');
    conversation.append(...Array.from({ length: 40 }, () => {
      const paragraph = document.createElement('p');
      paragraph.textContent = 'Long fixture answer content used to exercise mobile reading and composer collapse.';
      return paragraph;
    }));
    conversation.scrollTop = 0;
    conversation.dispatchEvent(new Event('scroll'));
  });
  for (let attempt = 0; attempt < 100 && await page.locator('#expandMobileComposer').evaluate(button => button.hidden); attempt++) await Bun.sleep(50);
  const composerState = await page.evaluate(() => ({
    hidden: document.querySelector('#expandMobileComposer').hidden,
    scrollHeight: document.querySelector('#conversation').scrollHeight,
    clientHeight: document.querySelector('#conversation').clientHeight,
    composerHeight: document.querySelector('.composer-dock').offsetHeight,
    activeId: globalThis.__codexWebuiDebug.state.active?.id,
  }));
  assert.equal(composerState.hidden, false, JSON.stringify(composerState));

  await page.locator('#toggleSidePanel').click();
  await page.locator('[data-side-panel-action=files]').click();
  await page.getByRole('treeitem', { name: 'README.md', exact: true }).locator('.explorer-row-line').click();
  await page.locator('.explorer-preview').getByRole('button', { name: 'Reference in chat', exact: true }).click();

  await page.waitForFunction(() => !document.querySelector('.composer-dock').classList.contains('composer-collapsed'));
  assert.match(await page.locator('#prompt').inputValue(), /@README\.md/);
  await page.waitForFunction(() => document.activeElement === document.querySelector('#prompt'));
  const focusState = await page.locator('#prompt').evaluate(input => ({ active: document.activeElement?.id, focused: document.activeElement === input }));
  assert.equal(focusState.focused, true, JSON.stringify(focusState));
  console.log('PASS: referencing a file on a narrow screen expands and focuses the composer');
} finally {
  await browser?.close();
  await fixture.close();
}
