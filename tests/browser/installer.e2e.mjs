import assert from 'node:assert/strict';
import { mkdtemp, cp, mkdir, access, rm, readFile, readlink, realpath, stat, writeFile } from 'node:fs/promises';
import { basename, join, resolve } from 'node:path';
import { createHash, randomBytes } from 'node:crypto';
import { tmpdir } from 'node:os';
import { command as distributionCommand } from '../../scripts/distribution.ts';
import { macAppSize } from '../../scripts/macos-size.ts';
import { detachMacVolume, dmgLayout } from '../../scripts/macos-dmg.ts';
import { macOSValidationSystem, macosMinimumVersion, macosSidebarSamples, macosVisibleSidebarThreshold } from '../../scripts/macos-validation.ts';
import { installedSystemDesktopSize, systemDesktopBudget } from '../../scripts/system-desktop-size.ts';
import { runMsi } from '../helpers/windows-msi.mjs';
const root=resolve(import.meta.dir,'../..'),installer=process.env.CODEX_WEBUI_INSTALLER;
const controlled=process.platform==='darwin'&&process.env.CRW36_LOCAL_DRIVER_ENABLE==='installed-window-controlled';
let work, installerCleanup, custody, stock, originalMount, verifyStockPortableSource, phase='install_preflight';
if(controlled&&!installer)console.log(JSON.stringify({state:'frozen_input_or_host_refused',diagnosticOnly:true,productAcceptance:false,diagnosticStage:phase}));
assert.ok(installer,'Test the actual installer, not a replacement build');
const command=async(args,cwd,options={})=>{
 if(!controlled)return distributionCommand(args,cwd,options);
 // Preserve the stock command and its own timeout. Standard job-level hard
 // timeout is still enforced by the parent; unknown work is quarantined.
 work.remaining();
 const value=await distributionCommand(args,cwd,{...options,stream:false});
 work.remaining();
 return value;
};
if(controlled) {
 try {
  const {Deadline}=await import('../diagnostics/crw36-installed/budget.mjs');
  const observer=await import('../diagnostics/crw36-installed/observe.mjs');
  verifyStockPortableSource=observer.verifyStockPortableSource;
  custody=await import('../diagnostics/crw36-installed/custody.mjs');
  stock=await import('../diagnostics/crw36-installed/stock-session.mjs');
  work=Deadline.after(245000);
  installerCleanup=new Deadline(work.endMs+12000,work.now);
  await observer.admitInstalledObservation(root,work.sub(10000));
  phase='install_portable_source';
  await verifyStockPortableSource(process.env,work.sub(6000));
 } catch {
  console.log(JSON.stringify({state:'frozen_input_or_host_refused',diagnosticOnly:true,productAcceptance:false,diagnosticStage:phase}));
  throw new Error('Isolated installed-product diagnostic refused before mount');
 }
}
phase='install_scope';
let temp;
try {
 work?.remaining();
 temp=await mkdtemp(join(tmpdir(),'crw-installer-'));
} catch (error) {
 if(controlled)console.log(JSON.stringify({state:'installed_observation_unqualified',diagnosticOnly:true,productAcceptance:false,diagnosticStage:phase}));
 throw error;
}
let mounted=false,installed=false,attachUnsettled=false,copyUnsettled=false,portableUnsettled=false,nativeStarted=false,nativeProof,sourceExecutableSHA;
let evidence, windowsEvidence;
const mount=join(temp,'mount'),destination=join(temp,'Installed application with spaces');
const uninstallLog=join(temp,'uninstall.log');
try {
 if(process.platform==='darwin') {
 phase='install_mount';
  evidence={format:1,status:'running',system:await macOSValidationSystem(),installer:basename(installer),sha256:createHash('sha256').update(await readFile(installer)).digest('hex'),sourceCommit:await command(['git','rev-parse','HEAD'],root),checks:{},manualAcceptance:['Safari download quarantine','Gatekeeper manual approval','real login/logout session']};
  if(!controlled)console.log('macOS installer validation:',JSON.stringify(evidence));
  await mkdir(mount);
  await command(['hdiutil','verify',installer],root);
  if(controlled) {
   originalMount=await work.io(()=>stock.mountPathFacts(mount));
   attachUnsettled=true;
  }
  await command(['hdiutil','attach','-nobrowse','-readonly','-mountpoint',mount,installer],root);
  mounted=true;
  if(controlled)originalMount=await work.io(()=>stock.verifyMountedAt(mount,originalMount));
  attachUnsettled=false;
 phase='install_integrity';
  const app=join(mount,'Codex Remote Web.app');
  evidence.checks.dmgIntegrityAndMount=true;
  await command(['plutil','-lint',join(app,'Contents/Info.plist')],root);
  const minimum=await command(['plutil','-extract','LSMinimumSystemVersion','raw','-o','-',join(app,'Contents/Info.plist')],root);
  assert.equal(minimum,macosMinimumVersion,'New-system testing must not raise the macOS 15 minimum');
  evidence.checks.minimumSystemVersion=minimum;
  await command(['codesign','--verify','--deep','--strict',app],root);
  if(controlled)sourceExecutableSHA=await work.io(async()=>createHash('sha256')
    .update(await readFile(join(app,'Contents','MacOS','Codex Remote Web'),{signal:AbortSignal.timeout(work.remaining(2000))})).digest('hex'));
  assert.equal(await readlink(join(mount,'Applications')),'/Applications');
  await access(join(mount,'.DS_Store'));
  await access(join(mount,'.background/installer.tiff'));
  assert.match(await readFile(join(mount,'Install Guide.html'),'utf8'),/Privacy & Security/);
 phase='install_retina';
  const representations=JSON.parse(await command(['swift','-e',`import AppKit
    let image = NSImage(contentsOfFile: CommandLine.arguments[1])!
    let sizes = image.representations.map { [$0.pixelsWide, $0.pixelsHigh] }.sorted { $0[0] < $1[0] }
    let result: [String: Any] = ["points": [Int(image.size.width), Int(image.size.height)], "pixels": sizes]
    print(String(data: try JSONSerialization.data(withJSONObject: result), encoding: .utf8)!)
  `,join(mount,'.background/installer.tiff')],root,{timeoutMs:60_000}));
  assert.deepEqual(representations,{points:[680,480],pixels:[[680,480],[1360,960]]},'Finder needs a real Retina representation without doubling the layout');
  const finderInfo=Buffer.from((await command(['xattr','-px','com.apple.FinderInfo',join(mount,'Install Guide.html')],root)).replace(/\s/g,''),'hex');
  assert.ok((finderInfo.readUInt16BE(8)&0x0400)!==0,'Guide must retain the Finder custom-icon flag after compression');
  const resourceFork=Buffer.from((await command(['xattr','-px','com.apple.ResourceFork',join(mount,'Install Guide.html')],root)).replace(/\s/g,''),'hex');
  assert.ok(resourceFork.length>1024,'Guide icon resource fork must survive remounting');
  evidence.checks.retinaBackground=representations;
  evidence.checks.guideCustomIcon={finderFlag:true,resourceBytes:resourceFork.length};
  // Read the layout from the final compressed image after remounting. A
  // background PNG alone is insufficient: Finder must restore its positions.
  const screenshot=join(controlled?temp:join(root,'.artifacts'),'macos-installer-native.png');
  const quoted='"'+mount.replaceAll('\\','\\\\').replaceAll('"','\\"')+'"';
  let layout;
  try { layout=await command(['osascript','-e',`tell application "Finder"
    activate
    set folderAlias to POSIX file ${quoted} as alias
    open folderAlias
    delay 2
    set w to container window of folderAlias
    set opts to icon view options of w
    set appPosition to position of item "Codex Remote Web.app" of folderAlias
    set targetPosition to position of item "Applications" of folderAlias
    set helpPosition to position of item "Install Guide.html" of folderAlias
    set windowBounds to bounds of w
    return {item 1 of appPosition, item 2 of appPosition, item 1 of targetPosition, item 2 of targetPosition, item 1 of helpPosition, item 2 of helpPosition, icon size of opts, item 1 of windowBounds, item 2 of windowBounds}
  end tell`],root); }
  finally { await command(['screencapture','-x','-m',screenshot],root); }
  const coordinates=layout.split(', ').map(Number);
  assert.equal(coordinates.length,9);
  const positions=coordinates.slice(0,7);
  assert.deepEqual(positions,[...dmgLayout.app,...dmgLayout.applications,...dmgLayout.help,dmgLayout.iconSize],`Final DMG lost Finder positions: ${layout}`);
  // Finder's background-picture getter throws -1728 on a read-only image
  // even when it renders correctly. Look for the background's arrow shaft
  // between the icons, relative to the window and allowing for title-bar size.
  const arrowShaftPoints=Number(await command(['swift','-e',`import AppKit
    import CoreGraphics
    let bitmap = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))!
    let display = CGDisplayBounds(CGMainDisplayID())
    let sx = Double(bitmap.pixelsWide) / display.width
    let sy = Double(bitmap.pixelsHigh) / display.height
    let x = Double(CommandLine.arguments[2])! - display.minX + ${dmgLayout.width / 2}
    let y = Double(CommandLine.arguments[3])! - display.minY + ${dmgLayout.app[1]}
    let left = Int((x-30)*sx), right = Int((x+30)*sx)
    let top = Int((y-5)*sy), bottom = Int((y+60)*sy)
    guard left >= 0, top >= 0, right <= bitmap.pixelsWide, bottom <= bitmap.pixelsHigh else {
      fatalError("Finder background marker is off screen")
    }
    var longest = 0
    for row in top..<bottom {
      var run = 0
      for column in left..<right {
        if let c = bitmap.colorAt(x: column, y: row)?.usingColorSpace(.sRGB),
           c.redComponent < 0.65, c.greenComponent < 0.65, c.blueComponent < 0.65 {
          run += 1
          longest = max(longest, run)
        } else { run = 0 }
      }
    }
    print(Double(longest)/sx)
  `,screenshot,...coordinates.slice(7).map(String)],root,{timeoutMs:60_000}));
  assert.ok(arrowShaftPoints>=26&&arrowShaftPoints<=50,`Final DMG background arrow was not rendered: ${arrowShaftPoints} points`);
  evidence.checks.finderLayoutAndBackground={positions,arrowShaftPoints,screenshot:'macos-installer-native.png'};
 phase='install_copy';
  evidence.checks.mountedSize=await macAppSize(app);
  assert.ok(evidence.checks.mountedSize.allocatedBytes<evidence.checks.mountedSize.logicalBytes*0.8,'Installed payload must actually use transparent filesystem compression');
  await mkdir(destination);
  const applePath=value=>'\"'+value.replaceAll('\\','\\\\').replaceAll('\"','\\\"')+'\"';
  // Exercise Finder's real copy path, as used by drag-to-install. A ditto
  // invocation forcing compression preservation would not prove user behavior.
  if(controlled)copyUnsettled=true;
  await command(['osascript','-e',`tell application \"Finder\" to duplicate (POSIX file ${applePath(app)} as alias) to (POSIX file ${applePath(destination)} as alias)`],root,{timeoutMs:120_000});
  if(controlled)copyUnsettled=false;
  evidence.checks.installedSize=await macAppSize(join(destination,'Codex Remote Web.app'));
  assert.ok(evidence.checks.installedSize.allocatedBytes<evidence.checks.installedSize.logicalBytes*0.8,'Copying out of DMG must preserve the reduced disk allocation');
 phase='install_detach';
  if(controlled) {
   await stock.stockDetachAndReadBack(mount,root,originalMount,detachMacVolume,{
    onGuard:(ok)=>{phase=ok?'install_detach':'install_stock_detach_identity';},
    onReadBack:()=>{phase='install_stock_detach_readback';},
   });
   work.remaining();
  } else await detachMacVolume(mount,root);
  mounted=false;
 phase='install_signatures';
  const contents=join(destination,'Codex Remote Web.app/Contents');
  await command(['codesign','--verify','--deep','--strict',join(destination,'Codex Remote Web.app')],root);
  for(const binary of ['Resources/gateway/codex-remote-web','Helpers/Background.app']) {
   await command(['codesign','--verify','--strict',join(contents,binary)],root);
  }
  evidence.checks.relocatedApplicationAndRuntimeSignatures=true;
  await assert.rejects(access(join(contents,'Frameworks/Electron Framework.framework')),'Native macOS application must not bundle Chromium');
  await assert.rejects(access(join(contents,'Resources/gateway/runtime/node')),'macOS DMG must not bundle a second JS runtime');
  await assert.rejects(access(join(contents,'Resources/gateway/node_modules/node-pty')));
  const gatewayManifest=JSON.parse(await readFile(join(contents,'Resources/gateway/release.json'),'utf8'));
  assert.equal(gatewayManifest.desktopRuntime,'native-go','macOS must ship the native Go gateway');
  assert.equal(gatewayManifest.runtimeIncluded,false);
  await assert.rejects(access(join(contents,'Resources/gateway/runtime')),'Go package must omit all JS runtimes');
  await assert.rejects(access(join(contents,'Resources/gateway/dist')),'Go package must omit the JS server');
  assert.ok(evidence.checks.installedSize.logicalBytes<28_000_000,'Native payload budget');
  assert.ok(evidence.checks.installedSize.allocatedBytes<18_000_000,'Native disk budget');
  evidence.checks.gatewayRuntime=gatewayManifest.desktopRuntime;
  evidence.checks.desktopRuntime='system AppKit/WebKit';
  process.env.CODEX_WEBUI_DESKTOP_EXECUTABLE=join(contents,'MacOS/Codex Remote Web');
  if(controlled) {
    const executable=await work.io(()=>realpath(process.env.CODEX_WEBUI_DESKTOP_EXECUTABLE));
    assert.equal(await work.io(async()=>createHash('sha256')
      .update(await readFile(executable,{signal:AbortSignal.timeout(work.remaining(2000))})).digest('hex')),sourceExecutableSHA);
    process.env.CRW36_INSTALLED_ROOT=await work.io(()=>realpath(temp));
    process.env.CRW36_INSTALLED_TARGET=executable;
    process.env.CRW36_INSTALLED_EXEC_SHA=sourceExecutableSHA;
    process.env.CODEX_WEBUI_DESKTOP_EXECUTABLE=executable;
  }
  process.env.CODEX_WEBUI_INSTALLED_DIRECTORY=join(contents,'Resources/gateway');
 } else if(process.platform==='win32') {
  await runMsi('/i',installer,join(temp,'install.log'),{destination});installed=true;
  await access(join(destination,'Codex Remote Web.exe'));
  await access(join(process.env.APPDATA,'Microsoft/Windows/Start Menu/Programs/Codex Remote Web/Codex Remote Web.lnk'));
  const installerBytes=(await stat(installer)).size;
  assert.ok(installerBytes<systemDesktopBudget.installerBytes,`Windows installer size ${installerBytes}`);
  windowsEvidence={format:1,platform:'win32',arch:process.arch,renderer:'system-webview2',sourceCommit:await command(['git','rev-parse','HEAD'],root),installer:basename(installer),sha256:createHash('sha256').update(await readFile(installer)).digest('hex'),installerBytes,installed:await installedSystemDesktopSize(destination)};
  process.env.CODEX_WEBUI_INSTALLED_DIRECTORY=join(destination,'resources/gateway');
  process.env.CODEX_WEBUI_DESKTOP_EXECUTABLE=join(destination,'Codex Remote Web.exe');
  process.env.CODEX_WEBUI_MSI_UNINSTALL_LOG=uninstallLog;
 } else throw new Error('Native installer test requires macOS or Windows');
 phase='install_portable_source';
 const portableRoot=controlled?await verifyStockPortableSource(process.env,work.sub(6000)):root;
 phase='install_portable';
 if(controlled)portableUnsettled=true;
 // Unchanged stock release smoke; same installed gateway from the DMG. Only
 // the opt-in caller supplies its exact signed packaging source as cwd.
 await command(['bun','run','test:portable'],portableRoot,{stream:true,timeoutMs:240_000});
 if(controlled)portableUnsettled=false;
 if(evidence)evidence.checks.installedGatewayAndPty=true;
 if(controlled) {
  // Reserve the budget before spawning, and take custody before even the
  // synchronous spawn call. Any failure until exact settlement quarantines.
 phase='install_native_budget';
  const cap=work.remaining(130000), prepared=work.now();
  assert(cap===130000);
  const nonce=randomBytes(32).toString('hex');
 phase='install_native_spawn';
  nativeStarted=true;
  const child=Bun.spawn(['node','tests/browser/macos-native.e2e.mjs'],{
    cwd:root,env:{...process.env,CRW36_CUSTODY_NONCE:nonce},stdin:'ignore',stdout:'pipe',stderr:'pipe'});
  nativeProof=await custody.awaitNativeChild(child,nonce,Math.max(1,cap-(work.now()-prepared)));
  throw new Error('Isolated installed diagnostic is not ordinary acceptance');
 }
 try {
  await command(['node',process.platform==='darwin'?'tests/browser/macos-native.e2e.mjs':'tests/browser/system-desktop.e2e.mjs'],root,
    {stream:true,timeoutMs:300_000});
 } catch(error) {
  if(evidence&&error.exitCode===42) {
   const lifecycle=await readFile(join(root,'.artifacts/macos-desktop-lifecycle.json'),'utf8').then(JSON.parse).catch(()=>null);
   const samples=macosSidebarSamples(lifecycle);
   if(lifecycle?.closeAndMinimizeReopen===true&&lifecycle.quitWithGatewayContinuity===true&&lifecycle.relaunchAndCleanUninstall===true&&samples?.some(sample=>sample.pixels<=macosVisibleSidebarThreshold)) {
    evidence.checks.installedDesktopLaunchAndLifecycle=true;
    evidence.failureCode='MACOS_VISIBLE_COMPOSITE';
   }
  }
  throw error;
 }
 if(controlled) throw new Error('Diagnostic route cannot produce ordinary installer acceptance');
 if(evidence) {
  for(const file of ['macos-desktop-overview.png','macos-desktop-settings-light.png','macos-desktop-settings-dark.png'])await access(join(root,'.artifacts',file));
  evidence.checks.installedDesktopLaunchUiAndLifecycle=true;
  evidence.status='passed';
 }
 if(installed) {
  installed=false; // Both live uninstall paths completed in the desktop test.
  await writeFile(join(root,'.artifacts/windows-desktop-installation.json'),JSON.stringify({...windowsEvidence,nativeControls:true,gatewaySurvivedWindowExit:true,uninstallWhileTrayRunning:true,featureUninstallWhileTrayRunning:true,uninstall:true},null,2)+'\n');
 }
 console.log('PASS: exact native installer, installation into a path with spaces, installed gateway/files/submissions/PTY and MSI uninstall');
} finally {
 if(controlled) {
  let cleanup;
  const budget=()=>cleanup??=installerCleanup.sub(12000);
  // The one stock detach is the sole attempt at this level. Unknown
  // attachment, partial Finder work, or stock detach failure quarantines.
  const reported=await custody.settleInstaller({nativeStarted,nativeProof,attachUnsettled:attachUnsettled||mounted,copyUnsettled,portableUnsettled,stage:phase,
    detachOwned:()=>{},
    removeOwned:()=>distributionCommand(['/bin/rm','-rf',temp],root,{timeoutMs:budget().remaining(3000)}),
    verifyAbsent:async()=>{
      try {await budget().io(()=>stat(temp));return false;}
      catch(error){return error.code==='ENOENT';}
    }});
  // First potential numerical diagnostic publication: exact native cleanup and
  // own installer-root absence were qualified. No path/token is published.
  console.log(JSON.stringify(reported));
 } else {
  if(mounted)await detachMacVolume(mount,root);
  if(installed&&await access(join(destination,'Codex Remote Web.exe')).then(()=>true,()=>false))await runMsi('/x',installer,join(temp,'cleanup-uninstall.log'));
  await rm(temp,{recursive:true,force:true});
 }
 if(evidence&&!controlled) {
  if(evidence.status!=='passed')evidence.status='failed';
  await mkdir(join(root,'.artifacts'),{recursive:true});
  await writeFile(join(root,'.artifacts/macos-installation-check.json'),JSON.stringify(evidence,null,2)+'\n');
 }
}
