import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {checkInitialOwnerProfile,ownerProbeFailureStage,readOwnerProfile,classify,frozenInputs,hostedAllowed,knownWebKit,observeInstalled,redactObservation,restoreMarker} from './observe.mjs';
import assert from 'node:assert/strict';
import {test} from 'node:test';

const make=(pattern)=>pattern.map((visible,i)=>({phase:['A0','B','A1'][i],
 external:{sha:(i===1?'b':'a').repeat(64),a:i===1?48:0,b:i===1?47:0,markerArea:48,scale:1,webArea:37800,webDark:visible?101:0},
 internal:{scale:1,webArea:37800,webDark:1344}}));
for (const [pattern,want] of [
 [[0,0,0],'owned_window_external_web_missing'], [[0,1,0],'native_marker_dependent_visibility'],
 [[1,1,1],'external_web_visible_in_diagnostic'], [[1,1,0],'inconclusive_variability']
]) test(want,()=>assert.equal(classify(make(pattern)),want));
for (const [name,fault] of [
 ['one stale marker cell',a=>a[2].external.b=48],
 ['reused frame',a=>a[1].external.sha=a[0].external.sha],
 ['insufficient web area',a=>a[2].external.webArea=1],
 ['inner software negative',a=>a[2].internal.webDark=0],
 ['small marker area',a=>a[0].external.markerArea=1],
 ['invalid marker count',a=>a[1].external.a=-1],
 ['invalid web count',a=>a[0].external.webDark=40000]
]) test(name,()=>{const a=make([0,0,0]);fault(a);assert.throws(()=>classify(a));});
test('ordinary local environment cannot enter the hosted observation',async()=>assert.equal((await observeInstalled({})).state,'hosted_gate_refused'));
export const syntheticLoaded={binding:'two-current-method-IMPs-single-loaded-image', imagePath:'/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit',
  bundleVersion:'22000.1.10.20',machoCurrentVersion:'22000.1.10',uuid:'fe92cf46-786d-42bf-922a-cd5b3f38211a'};
const guest={os:'27.0.1',build:'26A434',arch:'arm64',image:'20261216.0451.1'};
const restored={webkit:syntheticLoaded,state:0,marker:[0,0,0,0],pid:11,window:22,size:[1000,800],web:[0,29,1000,771],backing:1};
test('marker cleanup requires readback',async()=>{
  const calls=[];
  await restoreMarker(async action=>{calls.push(action); return action==='restore' ? true : restored;},restored);
  assert.deepEqual(calls,['restore','state']);
});
test('marker cleanup containing stale state is not accepted',async()=>assert.rejects(restoreMarker(async a=>a==='restore'?true:{...restored,state:1},restored)));
test('marker removal error does not turn into a passed verdict',async()=>assert.rejects(restoreMarker(async ()=>{throw Error('inert')})));

test('released marker readback may not retain the wrong geometry or titlebar pane',async()=>{
  for (const wrong of [{...restored,marker:[10,0,28,14]},{...restored,window:23}])
    await assert.rejects(restoreMarker(async a=>a==='restore'?true:wrong,restored));
});
test('only exact owner, repository, hosted job and first attempt are admitted',()=>{
 const eligible={CRW36_LOCAL_DRIVER_ENABLE:'installed-window-controlled',GITHUB_ACTIONS:'true',
   RUNNER_ENVIRONMENT:'github-hosted',RUNNER_OS:'macOS',RUNNER_ARCH:'ARM64',
   GITHUB_REPOSITORY:'danvilig/codex-remote-web',GITHUB_ACTOR:'danvilig',
   GITHUB_REF:'refs/heads/codex/crw36-owner-window-predicates',GITHUB_EVENT_NAME:'push',
   GITHUB_JOB:'installed_owner_b_only_once',GITHUB_RUN_ATTEMPT:'1',
   GITHUB_WORKFLOW_REF:'danvilig/codex-remote-web/.github/workflows/crw36-owner-b-only.yml@refs/heads/codex/crw36-owner-window-predicates'};
 assert.equal(hostedAllowed(eligible,1000),true);
 for (const [key,value] of [['GITHUB_ACTOR','not-danvilig'],['GITHUB_ACTOR','danvilig\nother'],
   ['GITHUB_REPOSITORY','danvilig/not-crw'],['GITHUB_WORKFLOW_REF','wrong-branch'],['GITHUB_RUN_ATTEMPT','2'],
   ['RUNNER_ENVIRONMENT','self-hosted'],['GITHUB_JOB','native-packages']]) assert.equal(hostedAllowed({...eligible,[key]:value},1000),false);
 assert.equal(hostedAllowed(eligible,0),false);
});
test('public diagnostic result allowlist does not serialize owner/path/token/strings',()=>{
 const rows=make([0,0,0]), extra='PRIVATE_FIXTURE_SENTINEL_5840';
 for (const row of rows) for (const obj of [row,row.external,row.internal]) Object.assign(obj,
   {owner:extra,token:extra,localPath:'/Users/'+extra,result:extra,untrustedMessage:extra});
 assert(!JSON.stringify(redactObservation(rows,syntheticLoaded,guest)).includes(extra));
 rows[0].phase=extra;
 assert.throws(()=>redactObservation(rows,syntheticLoaded,guest));
});

test('cannot enter the exact-input observer with missing host paths',async()=>await assert.rejects(frozenInputs({})));
test('no collector evidence is not product acceptance',async()=>{
 const r=await observeInstalled({});
 assert.deepEqual(r,{state:'hosted_gate_refused',diagnosticOnly:true,productAcceptance:false});
});

test('indeterminate marker geometry scale is not compared',()=>{
 const a=make([0,0,0]); Object.assign(a[2].external,{scale:2,webArea:151200});
 assert.throws(()=>classify(a));
});
test('diagnostic web ink uses equal physical ROI intensity despite two raster scales',()=>{
 const a=make([0,0,0]); for(const arm of a) {
   arm.external.webDark=100; arm.external.scale=2; arm.external.webArea=151200;
   arm.internal.webDark=1344; arm.internal.scale=2; arm.internal.webArea=151200;
 }
 assert.equal(classify(a),'owned_window_external_web_missing');
});

test('the current process loaded image UUID is required; a disk-only version is not an attestation',()=>{
  for(const x of [null,{bundleVersion:'22625.1.29.11.28'},
    {...syntheticLoaded,uuid:'00000000-0000-0000-0000-000000000000'},
    {...syntheticLoaded,imagePath:'/some/other/bin'},{...syntheticLoaded,machoCurrentVersion:'0.0.0'}])
    assert.throws(()=>knownWebKit(x));
});
test('observer output requires same current guest and allowlists image fields',()=>{
  assert.throws(()=>redactObservation(make([0,0,0]),syntheticLoaded,{...guest,arch:'x86_64'}));
  const x=redactObservation(make([0,0,0]),{...syntheticLoaded,foreignPath:'/private/OWNED_SECRET'},guest);
  assert.equal(x.loadedWebKit.uuid,syntheticLoaded.uuid);
  assert.equal(x.currentGuest.image,guest.image);
  assert(!JSON.stringify(x).includes('OWNED_SECRET'));
});

test('owner reply transport surfaces only exact Swift enum, never arbitrary child text',async()=>{
 const exec=promisify(execFile);
 for(const [raw,code,expected] of [
   ['owner_capture_preflight\n',64,'owner_capture_preflight'],
   ['owner_onscreen_unknown\n',64,'owner_onscreen_unknown'],
   ['owner_offscreen\n',64,'owner_offscreen'],
   ['owner_probe_host\ncontains-path',64,'owner_probe_transport'],
   ['owner_onscreen_unknown',64,'owner_probe_transport'],
   ['owner_onscreen_unknown\n',1,'owner_probe_transport'],
   ['owner_frame_dimensions\n',64,'owner_probe_transport'],
 ]) {
   const seen=[];
   await assert.rejects(readOwnerProfile(async()=> (await exec(process.execPath,
     ['-e','process.stderr.write(process.argv[1]);process.exit(Number(process.argv[2]));',raw,String(code)],
       {timeout:3000,killSignal:'SIGKILL'})).stdout,stage=>seen.push(stage)));
   assert.deepEqual(seen,[expected]);
 }
 assert.equal(ownerProbeFailureStage({code:64,killed:false,signal:null,stdout:'unowned-data',
   stderr:'owner_onscreen_unknown\n'}),'owner_probe_transport');
});
test('owner real helper timeout and malformed successful reply are separate and not capture',async()=>{
 const seen=[],exec=promisify(execFile);
 await assert.rejects(readOwnerProfile(async()=> (await exec(process.execPath,
   ['-e','setTimeout(()=>{},3000)'],{timeout:150,killSignal:'SIGKILL'})).stdout,stage=>seen.push(stage)));
 await assert.rejects(readOwnerProfile(async()=>'{unowned-data',stage=>seen.push(stage)));
 assert.deepEqual(seen,['owner_probe_deadline','owner_probe_reply']);
});
test('same initial owner compares only exact point dimensions, no X/Y or Retina scaling',()=>{
 const report=[],note=s=>report.push(s), state={pid:123,window:304,size:[960.5,620.25],backing:2};
 for(const origins of [[15,22],[-1200.25,-420.5]]) {
   checkInitialOwnerProfile({pid:123,window:304,bounds:[...origins,960.5,620.25]},123,state,note);
   assert.deepEqual(report.splice(0),['owner_profile_identity','owner_frame_dimensions']);
 }
 for(const [profile,stage] of [
   [{pid:124,window:304,bounds:[0,0,960.5,620.25]},'owner_profile_identity'],
   [{pid:123,window:305,bounds:[0,0,960.5,620.25]},'owner_profile_identity'],
   [{pid:123,window:304,bounds:[0,0,961,621]},'owner_frame_dimensions'],
   [{pid:123,window:304,bounds:[0,0,1921,1240.5]},'owner_frame_dimensions'],
 ]) {
   assert.throws(()=>checkInitialOwnerProfile(profile,123,state,note));
   assert.equal(report.pop(),stage);report.length=0;
 }
});
