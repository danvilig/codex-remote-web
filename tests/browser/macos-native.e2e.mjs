import assert from 'node:assert/strict';
import { spawn, execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { createInterface } from 'node:readline';
import { mkdtemp, mkdir, cp, writeFile, readFile, access, realpath, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from 'node:net';
import { setTimeout as delay } from 'node:timers/promises';
import { once } from 'node:events';
import { desktopConfig, desktopDirectory } from '../../src/shared/desktop-config.js';
import { readPrivate, writePrivate } from '../../src/server/desktop/private-store.js';
import { agentRequest } from '../../desktop/client.js';
import { macosSidebarSamples, macosVisibleSidebarThreshold } from '../../scripts/macos-validation.ts';
// Do not import browser-runtime in the controlled route: that helper makes
// .artifacts at module evaluation. Admission precedes every resource allocation.
const root=resolve(dirname(fileURLToPath(import.meta.url)),'../..');
const controlled=process.env.CRW36_LOCAL_DRIVER_ENABLE==='installed-window-controlled';
let observer, work, hardCleanup, cleanupLease, nativeStage='native_platform';
const cleanupBudget=()=>cleanupLease??=hardCleanup.sub(8000);
async function emit(state, code) {
  const receipt=typeof state==='string'?{state,diagnosticOnly:true,productAcceptance:false}:state;
  await new Promise((done,reject)=>process.stdout.write(JSON.stringify(receipt)+'\n',error=>error?reject(error):done()));
  process.exitCode=code;
}
if(controlled) {
  try {
    const {Deadline}=await import('../diagnostics/crw36-installed/budget.mjs');
    observer=await import('../diagnostics/crw36-installed/observe.mjs');
    work=Deadline.after(115000);
    hardCleanup=new Deadline(work.endMs+8000,work.now);
    assert.equal(process.platform,'darwin');
    nativeStage='native_input';
    await observer.admitInstalledObservation(root,work.sub(10000));
    // Use the installer-selected executable, never a free-standing opt-in app.
    nativeStage='native_executable';
    await observer.verifyInstalledExecutable(process.env,work.sub(3500));
    nativeStage='native_nonce';
    assert(/^[a-f0-9]{64}$/.test(process.env.CRW36_CUSTODY_NONCE||''));
  } catch {
    const rawNonce=process.env.CRW36_CUSTODY_NONCE||'';
    await emit({state:'unstaged_or_unqualified_installed_entry',diagnosticOnly:true,productAcceptance:false,
      diagnosticStage:nativeStage,...(/^[a-f0-9]{64}$/.test(rawNonce)?{custodyNonce:rawNonce}:{})},64);
  }
} else {
  await import('../helpers/browser-runtime.mjs');
}
if(controlled && process.exitCode===64) {
  // No local fixture directory, port, compiler or app process exists yet.
  process.exit(64);
}
// This harness runs under pinned Node; avoid Bun-only build helpers here.
async function command(args,cwd,{timeoutMs=60000,budget}={}) {
  const cap=budget?.remaining(timeoutMs)??timeoutMs;
  const {stdout}=await promisify(execFile)(args[0],args.slice(1),{
    cwd,timeout:cap,maxBuffer:8*1024*1024,...(budget?{killSignal:'SIGKILL'}:{})});
  budget?.remaining();
  return stdout.trim();
}
assert.equal(process.platform,'darwin');
const executable=process.env.CODEX_WEBUI_DESKTOP_EXECUTABLE;
assert.ok(executable);
let home,directory,env,application,launchAttempted=false,spawnedChild;
async function setup(budget) {
  const io=op=>budget?budget.io(op):op();
    nativeStage='setup_home';
  budget?.remaining(); home=await mkdtemp(join(tmpdir(),'macos-native-')); budget?.remaining();
  directory=desktopDirectory(home);
    nativeStage='setup_port';
  const port=await new Promise((resolve,reject)=>{
    const probe=createServer();
    probe.once('error',reject);
    const signal=budget?AbortSignal.timeout(budget.remaining(1500)):undefined;
    signal?.addEventListener('abort',()=>reject(new Error('controlled port reservation timed out')),{once:true});
    probe.listen({host:'127.0.0.1',port:0,signal},()=>{
      const value=probe.address().port;
      probe.close(err=>err?reject(err):resolve(value));
    });
  });
    nativeStage='setup_fixture';
  const fixture=join(home,'codex-fixture.mjs'),codex=join(home,'codex');
  await io(()=>cp(join(root,'tests/fixtures/codex'),fixture));
  await io(()=>cp(join(root,'tests/fixtures/product-demo.mjs'),join(home,'product-demo.mjs')));
  const quote = value => "'" + value.replaceAll("'", "'\\''") + "'";
  await io(()=>writeFile(codex, `#!/bin/sh\nif [ "\${1-}" = "--version" ]; then printf 'codex-fixture 0.1\\n'; exit 0; fi\nexec ${quote(process.execPath)} ${quote(fixture)} "$@"\n`, { mode: 0o700 }));
  await io(()=>writePrivate(join(directory,'config.json'),desktopConfig({initialized:true,enabled:false,autostart:false,cwd:home,codex,port,language:'en'},home)));
    nativeStage='setup_driver';
  const driver=join(home,'NativeTestDriver.dylib');
  await command(['xcrun','clang','-dynamiclib','-fobjc-arc','-framework','AppKit','-framework','WebKit','-mmacosx-version-min=15.0',join(root,'tests/helpers/macos-native-driver.m'),'-o',driver],root,{timeoutMs:60000,budget});
  env={...process.env,HOME:home,CODEX_HOME:join(home,'.codex'),CODEX_AUTH_PATH:join(home,'auth.json'),DYLD_INSERT_LIBRARIES:driver};
}
if(!controlled)await setup();
async function launch(budget) {
  budget?.remaining();
  if(controlled)launchAttempted=true;
  const child = spawn(executable, [], { env, stdio: ['pipe', 'pipe', 'pipe'] });
  if(controlled)spawnedChild=child;
  child.stdin.on('error', () => {});
  const pending = new Map(); let sequence = 0, logs = '';
  child.stderr.on('data', chunk => { logs += chunk; });
  const lines = createInterface({ input: child.stdout });
  lines.on('line', line => {
    let reply; try { reply = JSON.parse(line); } catch { return; }
    const entry = pending.get(reply.id); if (!entry) return;
    pending.delete(reply.id); clearTimeout(entry.timer);
    if (reply.error) entry.reject(new Error(reply.error)); else entry.resolve(reply.value);
  });
  child.on('error', error => { for (const item of pending.values()) { clearTimeout(item.timer); item.reject(error); } pending.clear(); });
  child.on('exit', code => { for (const item of pending.values()) { clearTimeout(item.timer); item.reject(new Error(`Native app exited ${code}: ${logs}`)); } pending.clear(); });
  const request = (action, extra = {}, timeout = 30000) => new Promise((resolve, reject) => {
    const id = ++sequence;
    const timer = setTimeout(() => { pending.delete(id); reject(new Error(`Native request timed out: ${action}; ${logs}`)); }, timeout);
    pending.set(id, { resolve, reject, timer }); child.stdin.write(JSON.stringify({ id, action, ...extra }) + '\n');
  });
  const evaluate = (script,timeout) => request('evaluate', { script },timeout);
  const app = { child, request, evaluate, logs: () => logs };
  application = app;
  if(budget) {
    const ready=budget.sub(15000);
    for (;;) {
      const cap=ready.remaining(1000);
      assert(child.exitCode===null&&child.signalCode===null);
      try {
        if(await evaluate("return Boolean(document.querySelector('#localAddress')?.textContent.startsWith('http://'))",cap))break;
      } catch { /* retry only while the original launch budget still admits a read */ }
      await ready.pause(150);
    }
    ready.remaining();
  } else {
    await waitFor(async () => evaluate("return Boolean(document.querySelector('#localAddress')?.textContent.startsWith('http://'))"), 'rendered native window');
  }
  return app;
}
async function waitFor(probe, label) {
  const deadline = Date.now() + 45000;
  let last;
  while (Date.now() < deadline) {
    try { const result = await probe(); if (result) return result; } catch (error) { last = error; }
    assert.ok(!application || application.child.exitCode === null, `Native app exited while waiting for ${label}: ${application?.logs()}`);
    await delay(150);
  }
  throw new Error(`Timed out waiting for ${label}: ${last?.message || application?.logs()}`);
}
const evaluate = script => application.evaluate(script);
async function click(selector) {
  // Match real interaction: wait for the asynchronously refreshed UI to
  // enable the control, then dispatch its click through the actual DOM.
  await waitFor(() => evaluate(`const node = document.querySelector(${JSON.stringify(selector)}); return Boolean(node && !node.disabled)`), `enabled ${selector}`);
  return evaluate(`document.querySelector(${JSON.stringify(selector)}).click(); return true`);
}
const select = (selector, value) => evaluate(`const node = document.querySelector(${JSON.stringify(selector)}); node.value = ${JSON.stringify(value)}; node.dispatchEvent(new Event('change', {bubbles:true})); return true`);
const ready = () => evaluate("return !document.querySelector('#desktopLanguage').disabled && !document.querySelector('[aria-busy=true]')");
async function sidebarPixels(image, left, top, width, budget) {
  const output = await command(['swift', '-e', `import AppKit
    let bitmap = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))!
    let scale = Double(bitmap.pixelsWide) / Double(CommandLine.arguments[4])!
    let left = Double(CommandLine.arguments[2])!, top = Double(CommandLine.arguments[3])!
    let xs = Int((left + 20) * scale)..<Int((left + 200) * scale)
    let ys = Int((top + 90) * scale)..<Int((top + 300) * scale)
    guard xs.lowerBound >= 0, ys.lowerBound >= 0, xs.upperBound <= bitmap.pixelsWide, ys.upperBound <= bitmap.pixelsHigh else {
      fatalError("Sidebar sampling window lies outside the capture")
    }
    var count = 0, light = 0
    for y in ys {
      for x in xs {
        guard let color = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else { continue }
        if max(color.redComponent,color.greenComponent,color.blueComponent) < 0.65 { count += 1 }
        if min(color.redComponent,color.greenComponent,color.blueComponent) > 0.8 { light += 1 }
      }
    }
    print(light > xs.count * ys.count / 2 ? count : 0)
  `, image, String(left), String(top), String(width)], root, {budget});
  assert.match(output, /^\d+$/, 'Missing sidebar pixel measurement');
  return Number(output);
}
async function visibleSidebar(suffix = '', privateBaseline) {
  if(!privateBaseline) await waitFor(async () => (await application.request('geometry')).visible, 'WindowServer visibility');
  const geometry = privateBaseline?.geometry ?? await application.request('geometry');
  const budget=privateBaseline?.budget;
  const scratch=privateBaseline?.scratch??join(root,'.artifacts');
  const onscreen = join(scratch, `macos-desktop-onscreen${suffix}.png`);
  let displayPixels = 0, displayError;
  try {
    await command(['screencapture', '-x', onscreen], root, {budget});
    displayPixels = await sidebarPixels(onscreen, geometry.left, geometry.top, geometry.screenWidth,budget);
  } catch (error) { if(privateBaseline)throw error; displayError = error; }
  const first=(window)=>({source:'stock-initial-display-and-window',display:displayPixels,window});
  if (displayPixels > macosVisibleSidebarThreshold) return privateBaseline?first(null):displayPixels;

  // WindowServer can capture the compositor's own window surface separately
  // from the display. Neither path asks WKWebView to redraw into a bitmap.
  const window = join(scratch, `macos-desktop-window${suffix}.png`);
  try {
    await command(['screencapture', '-x', '-o', '-l', String(geometry.windowID), window], root, {budget});
    const windowPixels = await sidebarPixels(window, geometry.windowLeft, geometry.windowTop, geometry.windowWidth,budget);
    if(privateBaseline)return first(windowPixels);
    console.log(`WindowServer${suffix}: display=${displayError ? displayError.message : displayPixels}, window=${windowPixels} sidebar ink pixels`);
    return Math.max(displayPixels, windowPixels);
  } catch (error) {
    if(privateBaseline)throw error;
    console.error(`WindowServer${suffix}: display=${displayPixels}; window capture failed: ${error.message}`);
    if (!displayError) return displayPixels;
  }
  throw displayError;
}
async function captureInitialStockWindow(owned, budget, noteCapture) {
  // Same first WindowServer pixel sampler as ordinary CI; nothing invokes
  // WebKit's software-snapshot path until this bound baseline qualifies.
  await budget.pause(500);
  const geometry=await application.request('geometry',{},budget.remaining(1400));
  assert(geometry.visible===true&&geometry.windowID===owned.window&&geometry.windowWidth===owned.size[0]&&
    geometry.windowLeft===owned.web[0]&&geometry.windowTop===owned.web[1]&&
    ['left','top','screenWidth'].every(k=>Number.isFinite(geometry[k]))&&geometry.screenWidth>0);
  // Whole-screen stock scratch is isolated from the native home. If this
  // command chain does not settle, the installer root is quarantined even
  // when the App/gateway can be closed by the ordinary B cleanup.
  noteCapture(true);
  const row=await visibleSidebar('',{geometry,budget,scratch:process.env.CRW36_INSTALLED_ROOT});
  noteCapture(false);
  return row;
}
async function closeApplication() {
  if (!application) return;
  const current = application;
  await current.request('quit');
  await waitFor(() => current.child.exitCode !== null, 'real tray exit');
  assert.equal(current.child.exitCode, 0);
  current.child.stdin.destroy(); application = null;
}
if (controlled) {
  let receipt={state:'installed_observation_unqualified',diagnosticOnly:true,productAcceptance:false};
  let priorStage,stockCaptureUnsettled=false;
  let helperPID,backgroundPID,installation,appExited=false,helperPidGone=false,backgroundPidGone=false,descriptorAbsent=false,homeAbsent=false;
  try {
    await setup(work);
    nativeStage='native_launch';
    await launch(work);
    nativeStage='native_descriptor';
    const installedExecutable=await work.io(()=>realpath(executable));
    const descriptor=await work.io(()=>readPrivate(join(directory,'agent.json')));
    assert(Number.isSafeInteger(descriptor?.pid)&&descriptor.pid>1&&typeof descriptor.installation==='string');
    assert.equal(await work.io(()=>realpath(descriptor.installation)),installedExecutable);
    installation=descriptor.installation;
    helperPID=descriptor.pid;
    receipt=await observer.observeInstalled({app:application,executable,root,agentPID:helperPID,recordFamily:pid=>{backgroundPID=pid;},reportStage:label=>{nativeStage=label;},work,cleanup:cleanupBudget,
      captureStockBaseline:(owned,budget)=>captureInitialStockWindow(owned,budget,state=>{stockCaptureUnsettled=state;})});
  } catch {
    // No existing full-display or rendered state diagnostics in this route.
  } finally {
    let cleanupAt='cleanup_app';
    try {
      const cleanup=cleanupBudget();
      if(launchAttempted) {
        const app=application, child=spawnedChild;
        assert(child&&app?.child===child);
        const stopped=()=>child.exitCode!==null||child.signalCode!==null;
        const waitBounded=async(ms)=>{
          if(stopped())return true;
          return Promise.race([once(child,'exit').then(()=>true).catch(()=>false),
            delay(cleanup.remaining(ms)).then(stopped)]);
        };
        await app.request('quit',{},cleanup.remaining(750)).catch(()=>{});
        if(!await waitBounded(1200)) {
          cleanup.remaining();
          child.kill('SIGKILL');
          if(!await waitBounded(1800))throw new Error('observable owned child exit missing');
        }
        appExited=stopped();
        assert(appExited);
      }
      cleanupAt='cleanup_gateway';
      if(helperPID&&installation) {
        await agentRequest(directory,'shutdown',undefined,{expectedInstallation:installation,timeoutMs:cleanup.remaining(500)}).catch(()=>{});
        // Fail if B never independently bound the exact background parent.
        assert(Number.isSafeInteger(backgroundPID)&&backgroundPID>1);
        const gateway=cleanup.sub(1600);
        for(;;) {
          gateway.remaining();
          const gone=pid=>{
            try {process.kill(pid,0);return false;}
            catch(error) {return error.code==='ESRCH';}
          };
          const exactPidGone=gone(helperPID), exactBackgroundGone=gone(backgroundPID);
          const absent=Symbol('fixture descriptor absent');
          const descriptor=await gateway.io(()=>readPrivate(join(directory,'agent.json'),absent)).catch(()=>false);
          if(exactPidGone&&exactBackgroundGone&&descriptor===absent) {
            helperPidGone=true;backgroundPidGone=true;descriptorAbsent=true;break;
          }
          await gateway.pause(100);
        }
      } else if(launchAttempted) {
        throw new Error('fixture helper unresolved after launch');
      }
      cleanupAt='cleanup_home';
      if(home) {
        await command(['/bin/rm','-rf',home],root,{timeoutMs:1500,budget:cleanup});
        try {await cleanup.io(()=>stat(home));}
        catch(error) {if(error.code==='ENOENT')homeAbsent=true;else throw error;}
        assert(homeAbsent);
      } else {
        homeAbsent=true;
      }
    } catch {
      priorStage=nativeStage;
      nativeStage=cleanupAt;
      receipt={state:'installed_fixture_settlement_unconfirmed',diagnosticOnly:true,productAcceptance:false};
    }
  }
  if(stockCaptureUnsettled&&receipt.state!=='installed_fixture_settlement_unconfirmed') {
    priorStage=nativeStage;
    nativeStage='stock_initial_scratch_unconfirmed';
    receipt={state:'observation_scratch_cleanup_unconfirmed',diagnosticOnly:true,productAcceptance:false};
  }
  // Direct private pipe to the verified staged installer, not a CI artifact.
  await emit({...receipt,custodyNonce:process.env.CRW36_CUSTODY_NONCE,diagnosticStage:nativeStage,
    ...(priorStage&&priorStage!=='native_qualified'?{priorStage}:{}),custody:{nodeScope:'direct-stdio-child',launchAttempted,appExited,helperPidGone,backgroundPidGone,descriptorAbsent,homeAbsent}},43);
  process.exit(43);
}
const menus = [];
let visibleCompositeFailure;
try {
  await launch();
  assert.deepEqual(await application.request('security'), { persistent: false, url: 'crw-desktop://settings/index.html', inspectable: false });
  assert.deepEqual(await evaluate("return [typeof window.require, typeof window.process, typeof window.Bun]"), ['undefined', 'undefined', 'undefined']);
  assert.equal((await evaluate("return await window.desktop.invoke('prepare')")).ok, false, 'Renderer cannot call host-only operations');
  assert.equal((await evaluate("return await window.desktop.invoke('cleanup-desktop', {directory:'/tmp'})")).ok, false);
  assert.equal((await evaluate("return await window.desktop.invoke('status', {padding:'a'.repeat(17000)}).then(()=>false,()=>true)")).valueOf(), true, 'Oversize messages are rejected before helper invocation');
  const secretRead = await evaluate("try { await import('crw-desktop://settings/../gateway/runtime/RUNTIMES.json'); return true } catch { return false }");
  assert.equal(secretRead, false, 'Custom scheme cannot expose the gateway tree');
  // Capture WindowServer first, before asking WebKit to render separately.
  // A correct WebKit snapshot does not prove its layers appeared onscreen.
  await delay(500);
  const pixels = await visibleSidebar();
  await application.request('snapshot', { path: join(root, '.artifacts/macos-desktop-overview.png') });
  const reopenedPixels = {};
  for (const mode of ['close', 'minimize']) {
    await application.request('window', {mode});
    await waitFor(async () => {
      const state = await application.request('window');
      return mode === 'close' ? !state.visible : state.minimized;
    }, `${mode} main window`);
    assert.ok(await application.request('window', {mode:'reopen'}), 'Launch Services must reopen the existing GUI process');
    await waitFor(async () => {
      const state = await application.request('window');
      return state.visible && !state.minimized;
    }, `restore ${mode} window`);
    await delay(500);
    reopenedPixels[mode] = await visibleSidebar(`-after-${mode}`);
  }
  const runningApps = await application.request('runningApps');
  assert.deepEqual(runningApps.foreground, [application.child.pid]);
  assert.ok(runningApps.backgroundPolicies.every(policy => policy === 2), 'Background helper must not appear in the Dock');
  await click('[data-page=configuration]');
  assert.equal(await evaluate("return document.querySelector('#projectPath').value"), home);
  for (const theme of ['light', 'dark']) {
    await select('#desktopTheme', theme);
    await waitFor(() => evaluate(`return document.documentElement.dataset.theme === '${theme}'`), theme);
    assert.equal(await evaluate('return document.documentElement.scrollWidth <= innerWidth'), true);
    await application.request('snapshot', { path: join(root, `.artifacts/macos-desktop-settings-${theme}.png`) });
  }
  await select('#desktopTheme', 'system');
  for (const [language, expected, title] of [['zh', ['显示主窗口', '打开工作区', '启动网关', '停止网关', '重启网关', '退出应用（网关继续运行）'], '网关设置'], ['en', ['Show main window', 'Open workspace', 'Start gateway', 'Stop gateway', 'Restart gateway', 'Quit App (gateway keeps running)'], 'Gateway settings']]) {
    await select('#desktopLanguage', language);
    await waitFor(async () => await ready() && await evaluate(`return document.querySelector('#pageTitle').textContent === ${JSON.stringify(title)}`), language + ' rendered language');
    const native = await application.request('menus');
    assert.deepEqual(native.tray, expected);
    assert.deepEqual(native.app, language === 'zh' ? ['Codex Remote Web', '编辑', '显示', '网关', '窗口', '帮助'] : ['Codex Remote Web', 'Edit', 'View', 'Gateway', 'Window', 'Help']);
    assert.ok(native.commands['Codex Remote Web'].includes(language === 'zh' ? '设置…' : 'Settings…'));
    assert.deepEqual(native.commands[language === 'zh' ? '网关' : 'Gateway'], expected.slice(1, 5));
    menus.push({ language, ...native });
    await click('[data-page=diagnostics]'); await click('#removeBackground');
    await waitFor(async () => (await application.request('confirmation'))?.buttons?.[0] === (language === 'zh' ? '取消' : 'Cancel'), 'localized native confirmation');
    assert.deepEqual((await application.request('confirmation')).buttons, language === 'zh' ? ['取消', '移除'] : ['Cancel', 'Remove']);
    await waitFor(ready, 'cancel completes'); await click('[data-page=configuration]');
  }
  // Save through the real renderer/host transaction; this also checks the
  // native shell uses the same config validation and registration rollback.
  const dependencies = await evaluate("return await window.desktop.invoke('dependencies')");
  assert.equal(dependencies.ok, true, JSON.stringify(dependencies)); assert.ok(dependencies.value.find(item=>item.name==='codex')?.ok, JSON.stringify(dependencies.value));
  assert.ok(dependencies.value.find(item=>item.name==='git')?.ok, JSON.stringify(dependencies.value));
  await waitFor(() => evaluate("return !document.querySelector('#save').disabled"), 'configuration becomes editable');
  await click('#save');
  await waitFor(async () => (await agentRequest(directory, 'status')).events.some(item => item.event === 'configuration-saved'), 'native config save');
  await waitFor(ready, 'config reply');
  await click('[data-page=overview]'); await click('#start');
  await waitFor(async () => (await agentRequest(directory, 'status')).local.phase === 'running', 'gateway ready');
  const state = await agentRequest(directory, 'status');
  await click('[data-page=configuration]'); await select('#desktopLanguage', 'zh');
  await waitFor(async () => await ready() && await evaluate("return document.documentElement.lang === 'zh-CN'"), 'Chinese while running');
  assert.equal((await agentRequest(directory, 'status')).local.pid, state.local.pid);
  await waitFor(async () => (await (await fetch(state.url + '/api/health')).json()).codex, 'fixture native connection');
  await closeApplication();
  assert.equal((await agentRequest(directory, 'status')).local.pid, state.local.pid);
  assert.equal((await (await fetch(state.url + '/api/health')).json()).codex, true);
  await launch();
  await waitFor(() => evaluate("return document.querySelector('#gatewayState').textContent === '运行中'"), 'reconnect and persisted Chinese');
  assert.equal((await application.request('menus')).app[1], '编辑');
  await click('[data-page=configuration]'); await select('#desktopLanguage', 'en');
  await waitFor(async () => await ready() && await evaluate("return document.documentElement.lang === 'en'"), 'English while running');
  assert.equal((await agentRequest(directory, 'status')).local.pid, state.local.pid);
  await click('[data-page=overview]'); await click('#stop');
  await waitFor(async () => (await agentRequest(directory, 'status')).local.pid === null, 'native stop');
  await waitFor(ready, 'stop reply');
  const sentinel = join(home, '.codex/account-preserved.txt'); await mkdir(join(home, '.codex'), { recursive: true }); await writeFile(sentinel, 'fixture account');
  const legacy = join(home, 'Library/Application Support/Codex Remote Web'); await mkdir(legacy, { recursive: true }); await writeFile(join(legacy, 'old-cache'), 'fixture');
  await application.request('confirmation', { response: true });
  await click('[data-page=diagnostics]'); await click('#cleanUninstall');
  await waitFor(() => application.child.exitCode !== null, 'clean uninstall');
  assert.equal(application.child.exitCode, 0); application = null;
  assert.equal(await readFile(sentinel, 'utf8'), 'fixture account');
  await assert.rejects(access(join(directory, 'config.json')));
  await assert.rejects(access(join(directory, 'agent.json')));
  await assert.rejects(access(legacy));
  await assert.rejects(access(executable), 'Disposable application moves to Trash');
  await writeFile(join(root, '.artifacts/macos-native-menus.json'), JSON.stringify(menus, null, 2) + '\n');
  const lifecycle = { ...runningApps, closeAndMinimizeReopen: true, quitWithGatewayContinuity: true, relaunchAndCleanUninstall: true, sidebarInkPixels: pixels, reopenedSidebarInkPixels: reopenedPixels };
  const samples = macosSidebarSamples(lifecycle);
  assert.ok(samples, 'Missing sidebar pixel evidence');
  await writeFile(join(root, '.artifacts/macos-desktop-lifecycle.json'), JSON.stringify(lifecycle, null, 2) + '\n');
  const blank = samples.filter(sample => sample.pixels <= macosVisibleSidebarThreshold);
  if (blank.length) visibleCompositeFailure = `Visible native window lost its WebKit composite: ${blank.map(sample => `${sample.phase}: ${sample.pixels} sidebar ink pixels`).join('; ')}`;
  else console.log('PASS: actual native WKWebView UI, restricted asset/bridge access, native menus/dialogs, saved settings/language, gateway continuity and clean uninstall');
} catch (error) {
  console.error('Native application diagnostics:', application?.logs());
  if (application) {
    console.error('Native rendered failure state:', await evaluate(`return {url:location.href,title:document.title,text:document.querySelector('#message')?.textContent,saveDisabled:document.querySelector('#save')?.disabled,invalid:[...document.querySelectorAll(':invalid')].map(n=>({id:n.id,value:n.value})),busy:[...document.querySelectorAll('[aria-busy]')].map(n=>({id:n.id,value:n.getAttribute('aria-busy')})),form:document.querySelector('#configuration')?.checkValidity()}`).catch(error=>error.message));
    await application.request('snapshot', {path:join(root,'.artifacts/macos-desktop-failure-webkit.png')}).catch(()=>{});
  }
  await command(['screencapture', '-x', join(root, '.artifacts/macos-desktop-failure.png')], root).catch(() => {});
  throw error;
} finally {
  await closeApplication().catch(() => { application?.child.kill(); });
  await agentRequest(directory, 'shutdown').catch(() => {});
  for (let i = 0; i < 100; i++) { try { await agentRequest(directory, 'status', undefined, { timeoutMs: 100 }); } catch { break; } await delay(100); }
  await rm(home, { recursive: true, force: true });
}
if (visibleCompositeFailure) {
  console.error(visibleCompositeFailure);
  process.exitCode = 42;
}
