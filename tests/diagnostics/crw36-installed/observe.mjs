import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { lstat, mkdtemp, mkdir, readdir, realpath, writeFile } from 'node:fs/promises';
import { basename, dirname, join, sep } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile } from 'node:child_process';
import { isDeepStrictEqual as equal, promisify } from 'node:util';
import { Deadline } from './budget.mjs';
import { knownOwnerProbeStage } from './stages.mjs';
import { bracketStockBaseline, qualifyStockBaseline } from './stock-session.mjs';

const runFile=promisify(execFile);
const ziph='ae40895c4deea98413de093632a9948633c557c5fa01b7ad120620217c355f7c';
const dmgh='54fb7a25bdd63095dff57037173a7fde5c2b3f7f9bc1eb4768bb4ca4cb551001';
const portableh='85510b66b7757e4be80fc98e16d7420ffb5681fed2bf00bf9d7392cffcf20d45';
const base='bd0d6cf89dc01f578b50a0f3b4f1f1bfd8d28faa';
const baseTree='7f596996707875b7123b75b8836b613b6ae8c9cd';
const portableSideH='c617b4f60c764267c885f1e5d899ba2396d3b9aec53801a02c7cf41d76facca8';
const result=state=>({state, diagnosticOnly:true,productAcceptance:false});
const delta=(a,b)=>Number(b-a)/1e6;
async function hash(path, maxBytes, deadline) {
  const h=createHash('sha256');
  let seen=0;
  for await(const data of createReadStream(path,{start:0,end:maxBytes,signal:AbortSignal.timeout(deadline.remaining())})) {
    seen+=data.length; assert(seen<=maxBytes); h.update(data);
  }
  assert.equal(seen,maxBytes);
  deadline.remaining();
  return h.digest('hex');
}
export function hostedAllowed(e, uid=process.getuid?.()) {
  return Number.isInteger(uid) && uid>0 && e.CRW36_LOCAL_DRIVER_ENABLE==='installed-window-controlled' &&
      e.GITHUB_ACTIONS==='true' && e.RUNNER_ENVIRONMENT==='github-hosted' && e.RUNNER_OS==='macOS' &&
      e.RUNNER_ARCH==='ARM64' && e.GITHUB_REPOSITORY==='danvilig/codex-remote-web' && e.GITHUB_ACTOR==='danvilig' &&
      e.GITHUB_REF==='refs/heads/codex/crw36-owner-window-predicates' && e.GITHUB_EVENT_NAME==='push' &&
      e.GITHUB_JOB==='installed_owner_b_only_once' && e.GITHUB_RUN_ATTEMPT==='1' &&
      e.GITHUB_WORKFLOW_REF==='danvilig/codex-remote-web/.github/workflows/crw36-owner-b-only.yml@refs/heads/codex/crw36-owner-window-predicates';
}
export async function frozenInputs(e,deadline=Deadline.after(10000)) {
  const path=e.CRW36_INPUT_ROOT;
  const root=await deadline.io(()=>realpath(path));
  const facts=await deadline.io(()=>lstat(root));
  assert(facts.isDirectory()&&facts.uid===process.getuid()&&(facts.mode&0o077)===0);
  const expected=[[e.CRW36_SOURCE_ARCHIVE,ziph,14133871],[e.CODEX_WEBUI_INSTALLER,dmgh,7682775],[e.CODEX_WEBUI_PORTABLE_ARCHIVE,portableh,5622263],
    [e.CODEX_WEBUI_PORTABLE_ARCHIVE+'.sha256',portableSideH,115]];
  for(const [file,sha,size] of expected) {
    const actual=await deadline.io(()=>realpath(file)), entry=await deadline.io(()=>lstat(file));
    assert(actual.startsWith(root+sep)&&entry.isFile()&&entry.uid===process.getuid()&&(entry.mode&0o222)===0);
    assert.equal(entry.size,size);
    assert.equal(await hash(actual,size,deadline),sha);
    const readback=await deadline.io(()=>lstat(file));
    assert(entry.ino===readback.ino&&entry.dev===readback.dev&&entry.size===readback.size&&entry.mtimeMs===readback.mtimeMs);
  }
}
export async function admitInstalledObservation(root,deadline=Deadline.after(10000)) {
  assert(hostedAllowed(process.env));
  const command=async(file,args)=>(await runFile(file,args,{cwd:root,timeout:deadline.remaining(2000),killSignal:'SIGKILL',maxBuffer:65536})).stdout.trim();
  assert.equal(await command('/usr/bin/git',['rev-parse','HEAD^']),base);
  assert.equal(await command('/usr/bin/sw_vers',['-productVersion']),'27.0.1');
  assert.equal(await command('/usr/bin/sw_vers',['-buildVersion']),'26A434');
  // Not inferred from the old archive or whatever currently lives on disk.
  // The opted-in test driver must independently attest the image actually
  // loaded in this exact app using current method addresses and on-image UUID.
  assert(/^[0-9]{8}\.[0-9]+\.[0-9]+$/.test(process.env.ImageVersion||''));
  assert.equal(await command('/usr/bin/uname',['-m']),'arm64');
  await frozenInputs(process.env,deadline);
}
export async function verifyStockPortableSource(e,deadline) {
  const root=await deadline.io(()=>realpath(e.CRW36_INPUT_ROOT));
  const source=join(root,'stock-source');
  assert.equal(e.CRW36_STOCK_PORTABLE_SOURCE,source);
  assert.equal(await deadline.io(()=>realpath(source)),source);
  const dir=await deadline.io(()=>lstat(source));
  assert(dir.isDirectory()&&dir.uid===process.getuid()&&(dir.mode&0o077)===0);
  for(const name of ['.git','node_modules']) {
    const f=await deadline.io(()=>lstat(join(source,name)));
    assert(f.isDirectory()&&f.uid===process.getuid());
  }
  const git=async(...args)=>(await runFile('/usr/bin/git',['-c','core.hooksPath=/dev/null','-c','core.fsmonitor=false',...args],{
    cwd:source,timeout:deadline.remaining(2000),killSignal:'SIGKILL',maxBuffer:8192,
    env:{PATH:'/usr/bin:/bin',HOME:root,LC_ALL:'C',GIT_CONFIG_NOSYSTEM:'1',GIT_CONFIG_GLOBAL:'/dev/null',
      GIT_TERMINAL_PROMPT:'0',GIT_NO_REPLACE_OBJECTS:'1',GIT_ALLOW_PROTOCOL:'file'},
  })).stdout.trim();
  assert.deepEqual((await git('rev-parse','HEAD','HEAD^{tree}')).split('\n'),[base,baseTree]);
  assert.equal(await git('status','--porcelain','--untracked-files=normal'),'');
  const tracked=new Set((await git('ls-tree','--name-only','HEAD')).split('\n'));
  // No unexpected ignored root config/preload is admitted. The only
  // out-of-tree content is the real Git metadata and locked dependencies.
  const names=await deadline.io(()=>readdir(source));
  assert(names.every(x=>tracked.has(x)||x==='.git'||x==='node_modules'));
  return source;
}
export async function verifyInstalledExecutable(e,deadline) {
  const root=await deadline.io(()=>realpath(e.CRW36_INSTALLED_ROOT));
  const runtimeTemp=await deadline.io(()=>realpath(tmpdir()));
  const directory=await deadline.io(()=>lstat(root));
  assert(dirname(root)===runtimeTemp&&/^crw-installer-[a-zA-Z0-9]{6}$/.test(basename(root))&&
    directory.isDirectory()&&directory.uid===process.getuid()&&(directory.mode&0o077)===0);
  const expected=join(root,'Installed application with spaces','Codex Remote Web.app','Contents','MacOS','Codex Remote Web');
  assert.equal(e.CRW36_INSTALLED_TARGET,expected);
  assert.equal(e.CODEX_WEBUI_DESKTOP_EXECUTABLE,expected);
  assert.equal(await deadline.io(()=>realpath(expected)),expected);
  const sourceHash=e.CRW36_INSTALLED_EXEC_SHA;
  const stat=await deadline.io(()=>lstat(expected));
  assert(/^[a-f0-9]{64}$/.test(sourceHash)&&stat.isFile()&&stat.uid===process.getuid()&&stat.size>0&&stat.size<50000000);
  assert.equal(await hash(expected,stat.size,deadline),sourceHash);
  const end=await deadline.io(()=>lstat(expected));
  assert(stat.ino===end.ino&&stat.dev===end.dev&&stat.size===end.size&&stat.mtimeMs===end.mtimeMs);
}
export function knownWebKit(value) {
  const expected="/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit";
  assert(value&&value.binding==='two-current-method-IMPs-single-loaded-image'&&value.imagePath===expected);
  assert(typeof value.bundleVersion==='string'&&/^[0-9]{1,6}(\.[0-9]{1,6}){1,7}$/.test(value.bundleVersion));
  assert(typeof value.machoCurrentVersion==='string'&&/^[0-9]{1,5}\.[0-9]{1,3}\.[0-9]{1,3}$/.test(value.machoCurrentVersion)
    &&value.machoCurrentVersion!=='0.0.0');
  assert(typeof value.uuid==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(value.uuid)
    &&value.uuid!=='00000000-0000-0000-0000-000000000000');
  return Object.fromEntries(['binding','imagePath','bundleVersion','machoCurrentVersion','uuid'].map(k=>[k,value[k]]));
}
function qualifiedCurrentGuest(guest) {
  assert(guest?.os==='27.0.1'&&guest?.build==='26A434'&&guest?.arch==='arm64'&&
    typeof guest.image==='string'&&/^[0-9]{8}\.[0-9]+\.[0-9]+$/.test(guest.image));
  return {os:guest.os,build:guest.build,arch:guest.arch,image:guest.image};
}
export function safeChildReceipt(error) {
  const invalid=()=>result('installed_child_execution_unqualified');
  if(error?.exitCode!==43 || typeof error.message!=='string')return invalid();
  const states=new Set(['installed_observation_unqualified','capture_or_identity_unqualified','hosted_gate_refused',
    'marker_restoration_unconfirmed','observation_scratch_cleanup_unconfirmed','installed_fixture_settlement_unconfirmed']);
  const measured=new Set(['owned_window_external_web_missing','native_marker_dependent_visibility',
    'external_web_visible_in_diagnostic','inconclusive_variability']);
  const rows=(Array.from(error.message.slice(-4000).split('\n')).reverse());
  for(const line of rows) {
    if(!line.startsWith('{')||line.length>3000)continue;
    let r; try {r=JSON.parse(line);} catch {continue;}
    if(r?.diagnosticOnly!==true||r?.productAcceptance!==false)continue;
    if(states.has(r.state))return result(r.state);
    if(!measured.has(r.state)||r.dmg!==dmgh||r.backend!=='WindowServer.ownedWindowID'
       ||!Array.isArray(r.counts)||r.counts.length!==3)continue;
    const counts=[];
    const scalarKeys=['markerA','markerB','markerArea','externalWebDark','externalWebArea',
      'externalScale','internalWebDark','internalWebArea','internalScale'];
    for(const [i,c] of r.counts.entries()){
      if(c?.phase!==['A0','B','A1'][i]||!scalarKeys.every(k=>Number.isSafeInteger(c[k])&&c[k]>=0&&c[k]<=151200))break;
      counts.push({phase:c.phase,...Object.fromEntries(scalarKeys.map(k=>[k,c[k]]))});
    }
    if(counts.length===3) {
      try {
        return {...result(r.state),dmg:dmgh,backend:'WindowServer.ownedWindowID',
          currentGuest:qualifiedCurrentGuest(r.currentGuest),loadedWebKit:knownWebKit(r.loadedWebKit),counts,stockBaseline:qualifyStockBaseline(r.stockBaseline)};
      } catch { continue; }
    }
  }
  return invalid();
}
export function classify(rows) {
  assert.deepEqual(rows.map(x=>x.phase), ['A0','B','A1']);
  const a=[rows[0],rows[2]];
  const b=rows[1];
  const validSHA=s=>typeof s==='string' && /^[a-f\d]{64}$/.test(s);
  const range=(n,limit)=>Number.isSafeInteger(n)&&n>=0&&n<=limit;
  const boundedScale=(v)=>[1,2].includes(v.scale)&&v.webArea===37800*v.scale*v.scale;
  const density=(v)=>v.webDark/(v.scale*v.scale);
  assert(rows.every(x=>validSHA(x.external.sha) && density(x.internal)>100 &&
      boundedScale(x.external)&&boundedScale(x.internal)&&x.external.scale===rows[0].external.scale&&
      x.internal.scale===rows[0].internal.scale&&
      range(x.external.webDark,x.external.webArea)&&range(x.internal.webDark,x.internal.webArea)&&
      range(x.external.a,x.external.markerArea)&&range(x.external.b,x.external.markerArea)));
  assert(a.every(x=>x.external.sha!==b.external.sha && [48,192].includes(x.external.markerArea)
      && x.external.a<.1*x.external.markerArea && x.external.b<.1*x.external.markerArea));
  assert([48,192].includes(b.external.markerArea)&&b.external.a>=.9*b.external.markerArea&&b.external.b>=.9*b.external.markerArea);
  const web=rows.map(x=>density(x.external)>100).map(Number).join('');
  return ({'000':'owned_window_external_web_missing','010':'native_marker_dependent_visibility',
           '111':'external_web_visible_in_diagnostic'})[web]||'inconclusive_variability';
}
export function redactObservation(rows,loadedWebKit,currentGuest) {
  return {...result(classify(rows)),dmg:dmgh,backend:'WindowServer.ownedWindowID',
    currentGuest:qualifiedCurrentGuest(currentGuest),loadedWebKit:knownWebKit(loadedWebKit),counts:rows.map(({phase,external,internal})=>({phase,markerA:external.a,markerB:external.b,
      markerArea:external.markerArea,externalWebDark:external.webDark,externalWebArea:external.webArea,externalScale:external.scale,
      internalWebDark:internal.webDark,internalWebArea:internal.webArea,internalScale:internal.scale}))};
}
function anchor(v) { return [v.pid,v.window,v.size,v.web,v.backing,knownWebKit(v.webkit)]; }
export async function restoreMarker(control, initial) {
  assert.equal(await control('restore'),true);
  const restored=await control('state');
  assert.equal(restored.state,0);
  assert.deepEqual(restored.marker,[0,0,0,0]);
  assert(equal(anchor(restored),anchor(initial)));
}
export function ownerProbeFailureStage(error) {
  if(error?.message==='controlled diagnostic deadline' || (error?.killed===true&&error?.signal==='SIGKILL'))
    return 'owner_probe_deadline';
  if(error?.code===64 && !error.signal && !error.killed && error.stdout==='' && typeof error.stderr==='string') {
    const stage=error.stderr.slice(0,-1);
    if(error.stderr===stage+'\n'&&knownOwnerProbeStage(stage))return stage;
  }
  return 'owner_probe_transport';
}
export async function readOwnerProfile(run,report) {
  let raw;
  try { raw=await run(); }
  catch(error) { report(ownerProbeFailureStage(error)); throw error; }
  try { return JSON.parse(raw); }
  catch(error) { report('owner_probe_reply'); throw error; }
}
export function checkInitialOwnerProfile(profile, appPID, state, report) {
  report('owner_profile_identity');
  assert(profile?.pid===appPID&&profile.window===state.window);
  report('owner_frame_dimensions');
  // Like the original check, compare only point dimensions, not either
  // coordinate origin or backing-pixel scale. No tolerance is introduced.
  assert(equal(profile.bounds.slice(2),state.size));
}
export async function observeInstalled({app, executable, root, agentPID, recordFamily, captureStockBaseline, reportStage=()=>{}, work=Deadline.after(115000), cleanup=()=>Deadline.after(8000)}) {
  reportStage('observe_input');
  if (!hostedAllowed(process.env)) return result('hosted_gate_refused');
  // No live workflow is included. A future reviewed branch must be one child of the frozen merge.
  let temp,initial,markAttempted=false;
  let disposition=result('capture_or_identity_unqualified');
  let active=work;
  const command=async(file,args,ms=1500)=> {
    const cap=active.remaining(ms);
    const {stdout}=await runFile(file,args,{cwd:root,timeout:cap,killSignal:'SIGKILL',maxBuffer:65536});
    active.remaining();
    return stdout.trim();
  };
  const control=(phase,extra={})=>{
    const cap=active.remaining(1400);
    return app.request('crw36OwnedControl',{phase,expires:Date.now()+Math.min(cap,1150),...extra},cap);
  };
  try {
    // Recheck proof at the observer boundary despite the earlier installer preflight.
    await admitInstalledObservation(root,work.sub(10000));
    reportStage('observe_executable');
    await verifyInstalledExecutable(process.env,work.sub(3500));
    const child=app.child;
    assert(Number.isSafeInteger(child.pid)&&child.pid>1&&child.exitCode===null);
    reportStage('observe_compile');
    work.remaining(); temp=await mkdtemp(join(tmpdir(),'crw36-owned-window-')); work.remaining();
    const local=join(temp,'window-facts'), modules=join(temp,'modules');
    await work.io(()=>mkdir(modules,{mode:0o700}));
    await command('/usr/bin/xcrun',['swiftc','-O','-parse-as-library','-warnings-as-errors','-module-cache-path',modules,
      join(root,'tests','diagnostics','crw36-installed','WindowFacts.swift'),'-o',local],90000);
    reportStage('observe_family');
    const family=JSON.parse(await command(local,['family',String(child.pid),String(agentPID),executable]));
    assert(family.app===child.pid&&family.agent===agentPID&&Number.isSafeInteger(family.background)&&family.background>1&&
      new Set([family.app,family.agent,family.background]).size===3&&
      ['appBirth','agentBirth','backgroundBirth'].every(k=>typeof family[k]==='string'&&/^[0-9]+:[0-9]+$/.test(family[k])));
    recordFamily(family.background);
    reportStage('observe_window');
    try {initial=await control('state');}
    catch(error) {
      if(['observe_activity','observe_window','observe_geometry','observe_webkit'].includes(error?.message))
        reportStage(error.message);
      throw error;
    }
    assert(initial.pid===child.pid&&initial.state===0&&initial.window>1);
    reportStage('observe_webkit');
    const webkit=knownWebKit(initial.webkit);
    const sampleOwner=async state=>readOwnerProfile(
      ()=>command(local,['owner',String(child.pid),String(state.window),executable]),reportStage);
    reportStage('observe_owner');
    const profile=await sampleOwner(initial);
    checkInitialOwnerProfile(profile,child.pid,initial,reportStage);
    const baseline=work.sub(32000);
    active=baseline;
    const stockBaseline=await bracketStockBaseline({initial,profile,state:()=>control('state'),owner:sampleOwner,
      capture:(state)=>captureStockBaseline(state,baseline),report:reportStage});
    const sweep=work.sub(10000);
    active=sweep;
    reportStage('marker_prepare');
    markAttempted=true;
    await control('prepare');
    const rows=[];
    const start=process.hrtime.bigint();
    let marker;
    for (let i=0; i<3; i++) {
      active=sweep.sub(3000);
      const phase=['A0','B','A1'][i], op=[null,'show','hide'][i];
    reportStage('marker_toggle');
      if(op)await control(op);
      await active.pause(120);
      const from=process.hrtime.bigint();
    reportStage('frame_owner');
      const state=await control('state');
      assert(child.exitCode===null&&state.state===i+1&&equal(anchor(state),anchor(initial)));
      if(i===0)marker=state.marker;
      assert(equal(state.marker,marker)&&state.marker[2]>=24&&state.marker[3]>=12);
      const before=await sampleOwner(state);
      assert(equal(before,profile));
      const external=join(temp,phase+'-external.png'), internal=join(temp,phase+'-internal.png');
      // Reuse the existing WindowServer window-id-only backend. No whole-display
      // fallback and no shareable-window/desktop enumeration in this observer.
    reportStage('external_capture');
      await command('/usr/sbin/screencapture',['-x','-o','-l',String(state.window),external],1500);
      const captured=process.hrtime.bigint();
    reportStage('frame_owner');
      const after=await sampleOwner(state);
      assert.equal(child.exitCode,null);
      assert(equal(after,before)&&equal(await control('state'),state));
      // Only the verified key window's WK view can answer this diagnostic
      // action, including a second in-driver identity check on callback.
    reportStage('internal_snapshot');
      const img=await control('snapshot',{anchor:state});
      assert(typeof img==='string'&&img.length>0&&img.length<=1398104&&/^[A-Za-z0-9+/]+={0,2}$/.test(img));
      await active.io(()=>writeFile(internal,Buffer.from(img,'base64'),{mode:0o600,flag:'wx',signal:AbortSignal.timeout(active.remaining())}));
      const snapshot=process.hrtime.bigint();
      assert(equal(await control('state'),state)&&equal(await sampleOwner(state),profile));
    reportStage('pixel_decode');
      const audited=process.hrtime.bigint();
      assert(delta(from,audited)<=2200&&captured<snapshot&&delta(start,audited)<=9000);
      const ext=JSON.parse(await command(local,['pixels',external,state.size.join(','),state.web.join(','),'readPixelsOnly',marker.join(',')]));
      const [,,w,h]=state.web;
      const inner=JSON.parse(await command(local,['pixels',internal,[w,h].join(','),[0,0,w,h].join(','),'readPixelsOnly']));
      assert(ext.scale===state.backing);
      assert(delta(from,process.hrtime.bigint())<=3000&&delta(start,process.hrtime.bigint())<=10000);
      rows.push({phase,external:ext,internal:inner});
    }
    reportStage('pixel_classify');
    disposition={...redactObservation(rows,webkit,{os:'27.0.1',build:'26A434',arch:'arm64',image:process.env.ImageVersion}),stockBaseline};
    reportStage('native_qualified');
  } catch {
    // No raw error, paths, window details or unqualified images in CI logs.
  } finally {
    try {active=cleanup();}
    catch {reportStage('raw_cleanup');return result('observation_scratch_cleanup_unconfirmed');}
    if(markAttempted) {
      try {
        active=active.sub(2500);
        await restoreMarker(control,initial);
      } catch { reportStage('marker_restore'); disposition=result('marker_restoration_unconfirmed'); }
    }
    if(temp) {
      try { active=cleanup().sub(2000); await command('/bin/rm',['-rf',temp],2000); }
      catch { reportStage('raw_cleanup'); disposition=result('observation_scratch_cleanup_unconfirmed'); }
    }
  }
  return disposition;
}
