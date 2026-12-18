import assert from 'node:assert/strict';
import {test} from 'node:test';
import {awaitNativeChild,provedNativeExit,settleInstaller} from './custody.mjs';

const nonce='7'.repeat(64);
const passProof={nodeScope:'direct-stdio-child',launchAttempted:true,appExited:true,
  helperPidGone:true,backgroundPidGone:true,descriptorAbsent:true,homeAbsent:true};
const dmg='54fb7a25bdd63095dff57037173a7fde5c2b3f7f9bc1eb4768bb4ca4cb551001';
const positive={state:'owned_window_external_web_missing',diagnosticOnly:true,productAcceptance:false,
  dmg,backend:'WindowServer.ownedWindowID',
  currentGuest:{os:'27.0.1',build:'26A434',arch:'arm64',image:'20261216.0451.1'},
  loadedWebKit:{binding:'two-current-method-IMPs-single-loaded-image',imagePath:'/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit',
    bundleVersion:'22000.1.10.20',machoCurrentVersion:'22000.1.10',uuid:'fe92cf46-786d-42bf-922a-cd5b3f38211a'},

  stockBaseline:{source:'stock-initial-display-and-window',display:0,window:0},
  counts:['A0','B','A1'].map(phase=>({phase,markerA:phase==='B'?48:0,markerB:phase==='B'?48:0,markerArea:48,
    externalWebDark:0,externalWebArea:37800,externalScale:1,internalWebDark:1300,internalWebArea:37800,internalScale:1})),
  custodyNonce:nonce,custody:passProof};
function calls(){
  const log=[];
  return [log,{detachOwned:async()=>log.push('detach'),removeOwned:async()=>log.push('remove'),
    verifyAbsent:async()=>{log.push('verify');return true;}}];
}
async function assertKept(input){
  const [log,c]=calls();
  const result=await settleInstaller({...input,...c});
  assert.deepEqual(log,[]);
  assert.deepEqual(result,{state:'installer_scope_quarantined_unconfirmed',diagnosticOnly:true,productAcceptance:false});
}
const stream=(txt)=> (async function*(){if(txt)yield Buffer.from(txt);})();
test('exact exit and scope cleanup occur before any eligible measured receipt',async()=>{
  const [log,c]=calls();
  const settled=provedNativeExit(43,JSON.stringify(positive),nonce);
  assert.equal(settled.settlement,'verified');
  const result=await settleInstaller({nativeStarted:true,nativeProof:settled,...c});
  assert.deepEqual(log,['detach','remove','verify']);
  assert.equal(result.state,positive.state);
  assert(!JSON.stringify(result).includes(nonce));
  assert.equal(result.productAcceptance,false);
});
test('wrapper timeout even after plausible stdout quarantines without touching install',async()=>{
  const kills=[];
  const child={exited:new Promise(()=>{}),stdout:stream(JSON.stringify(positive)),stderr:stream('ignored fake'),
    kill(signal){kills.push(signal);}};
  const result=await awaitNativeChild(child,nonce,10);
  assert.deepEqual(kills,['SIGKILL']);
  assert.equal(result.settlement,'unknown');
  await assertKept({nativeStarted:true,nativeProof:result});
});
test('stderr fake, wrong exit/nonce, duplicate lines and unproved descendants never delete',async()=>{
  for(const [exit,wire] of [
    [0,JSON.stringify(positive)],
    [43,JSON.stringify({...positive,custodyNonce:'1'.repeat(64)})],
    [43,JSON.stringify({...positive,loadedWebKit:undefined})],
    [43,JSON.stringify({...positive,stockBaseline:undefined})],
    [43,JSON.stringify({...positive,stockBaseline:{...positive.stockBaseline,window:1}})],
    [43,JSON.stringify({...positive,custody:{...passProof,appExited:false}})],
    [43,JSON.stringify({...positive,custody:{...passProof,helperPidGone:false}})],
    [43,JSON.stringify({...positive,custody:{...passProof,backgroundPidGone:false}})],
    [43,JSON.stringify({...positive,custody:{...passProof,descriptorAbsent:false}})],
    [43,JSON.stringify({...positive,custody:{...passProof,homeAbsent:false}})],
    [43,JSON.stringify({...positive,state:'marker_restoration_unconfirmed'})],
    [43,JSON.stringify(positive)+'\n'+JSON.stringify(positive)],
  ]) await assertKept({nativeStarted:true,nativeProof:provedNativeExit(exit,wire,nonce)});
  const stderrOnly={exited:Promise.resolve(43),stdout:stream(''),stderr:stream(JSON.stringify(positive)),kill(){assert.fail('not timed out');}};
  await assertKept({nativeStarted:true,nativeProof:await awaitNativeChild(stderrOnly,nonce,50)});
});
test('missing child after attempted spawn, unsettled attach, copy and portable launch quarantine',async()=>{
  for(const x of [{nativeStarted:true},{attachUnsettled:true},{copyUnsettled:true},{portableUnsettled:true}]) await assertKept(x);
});
test('an inert proved no-launch child is removable but never eligible',async()=>{
  const [log,c]=calls();
  const nativeProof=provedNativeExit(43,JSON.stringify({state:'installed_observation_unqualified',
    diagnosticOnly:true,productAcceptance:false,custodyNonce:nonce,custody:{nodeScope:'direct-stdio-child',
      launchAttempted:false,appExited:false,helperPidGone:false,backgroundPidGone:false,descriptorAbsent:false,homeAbsent:true}}),nonce);
  assert.equal(nativeProof.settlement,'never-started');
  const out=await settleInstaller({nativeStarted:true,nativeProof,...c});
  assert.deepEqual(log,['detach','remove','verify']);
  assert.equal(out.state,'installed_observation_unqualified');
  assert.equal(out.counts,undefined);
});
test('outer cleanup failure or absence unconfirmed suppresses previously valid counts',async()=>{
  const nativeProof=provedNativeExit(43,JSON.stringify(positive),nonce);
  for(const [point,expected] of [['detachOwned',[]],['removeOwned',['detach']],['verifyAbsent',['detach','remove']]]) {
    const [log,c]=calls();
    c[point]=async()=>{throw new Error('inert failure without raw path log');};
    const out=await settleInstaller({nativeStarted:true,nativeProof,...c});
    assert.deepEqual(log,expected);
    assert.deepEqual(out,{state:'installer_cleanup_unconfirmed',diagnosticOnly:true,productAcceptance:false});
  }
});

test('stage reasons stay distinct and raw or mismatched nonce cannot label a result',async()=>{
  for (const [code,wire,stage] of [
    [64,JSON.stringify({state:'unstaged_or_unqualified_installed_entry',diagnosticOnly:true,
      productAcceptance:false,custodyNonce:nonce,diagnosticStage:'native_executable'}),'native_executable'],
    [0,JSON.stringify({...positive,diagnosticStage:'native_qualified'}),'native_exit'],
    [43,JSON.stringify({...positive,custodyNonce:'b'.repeat(64),diagnosticStage:'native_launch'}),'native_nonce_receipt'],
    [43,JSON.stringify({...positive,custody:{...passProof,appExited:false},diagnosticStage:'cleanup_app'}),'cleanup_app'],
    [43,JSON.stringify({...positive,custody:{...passProof,appExited:false},diagnosticStage:'/secret/raw'}),'native_fixture_settlement'],
    [43,'application output','native_wire'],
  ]) {
    const nativeProof=provedNativeExit(code,wire,nonce);
    assert.equal(nativeProof.settlement,'unknown'); assert.equal(nativeProof.diagnosticStage,stage);
    const [t,fns]=calls();
    const result=await settleInstaller({nativeStarted:true,nativeProof,stage:'install_native_spawn',...fns});
    assert.equal(result.diagnosticStage,stage); assert.equal(result.counts,undefined); assert.deepEqual(t,[]);
    assert(!JSON.stringify(result).includes('/secret/raw'));
  }
});

test('qualified 43 for the exact native and root closure is labeled; failed root readback is not',async()=>{
  const nativeProof=provedNativeExit(43,JSON.stringify({...positive,diagnosticStage:'native_qualified'}),nonce);
  const [t,fns]=calls();
  const out=await settleInstaller({nativeStarted:true,nativeProof,stage:'install_native_spawn',...fns});
  assert.equal(out.diagnosticStage,'native_qualified');
  assert.deepEqual(t,['detach','remove','verify']);assert.equal(out.counts.length,3);
  const result=await settleInstaller({nativeStarted:true,nativeProof,stage:'install_native_spawn',...fns,verifyAbsent:async()=>false});
  assert.equal(result.diagnosticStage,'installer_absence');assert.equal(result.counts,undefined);
});

test('failed baseline capture can settle app but still quarantines private stock screenshots',async()=>{
  const bad={state:'observation_scratch_cleanup_unconfirmed',diagnosticOnly:true,productAcceptance:false,
    custodyNonce:nonce,custody:passProof,diagnosticStage:'stock_initial_scratch_unconfirmed',priorStage:'stock_initial_capture'};
  const proof=provedNativeExit(43,JSON.stringify(bad),nonce);
  assert.equal(proof.settlement,'unknown');
  assert.equal(proof.diagnosticStage,'stock_initial_scratch_unconfirmed');
  assert.equal(proof.priorStage,'stock_initial_capture');
  const [trace,callbacks]=calls();
  const result=await settleInstaller({nativeStarted:true,nativeProof:proof,stage:'install_native_spawn',...callbacks});
  assert.deepEqual(trace,[]);
  assert.equal(result.state,'installer_scope_quarantined_unconfirmed');
  assert.equal(result.counts,undefined);
});
