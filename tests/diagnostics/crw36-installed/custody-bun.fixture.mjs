// Actual pinned Bun/Node stream transport with no app, window, mount or capture.
import assert from 'node:assert/strict';
import {awaitNativeChild,settleInstaller} from './custody.mjs';

const mode=process.argv[2], node=process.argv[3], nonce='a'.repeat(64);
assert(mode&&node?.startsWith('/'));
const checks={nodeScope:'direct-stdio-child',launchAttempted:true,appExited:true,helperPidGone:true,
  backgroundPidGone:true,descriptorAbsent:true,homeAbsent:true};
const receipt={state:'owned_window_external_web_missing',diagnosticOnly:true,productAcceptance:false,diagnosticStage:'native_qualified',
  dmg:'54fb7a25bdd63095dff57037173a7fde5c2b3f7f9bc1eb4768bb4ca4cb551001',backend:'WindowServer.ownedWindowID',
  currentGuest:{os:'27.0.1',build:'26A434',arch:'arm64',image:'20261216.0451.1'},
  loadedWebKit:{binding:'two-current-method-IMPs-single-loaded-image',imagePath:'/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit',
    bundleVersion:'22625.1.29.11.28',machoCurrentVersion:'625.1.29',uuid:'78738128-1ef2-46cf-9a9c-d43814bac31b'},
  stockBaseline:{source:'stock-initial-display-and-window',display:0,window:0},
  counts:['A0','B','A1'].map(phase=>({phase,markerA:phase==='B'?48:0,markerB:phase==='B'?48:0,markerArea:48,
    externalWebDark:0,externalWebArea:37800,externalScale:1,internalWebDark:1344,internalWebArea:37800,internalScale:1})),
  custodyNonce:nonce,custody:checks};
if(mode==='parent_recheck')receipt.counts[0].markerArea=0;
if(mode==='early_native'){
  receipt.state='unstaged_or_unqualified_installed_entry';receipt.diagnosticStage='native_executable';
}
if(mode==='cleanup_native'){
  receipt.state='installed_fixture_settlement_unconfirmed';receipt.diagnosticStage='cleanup_gateway';receipt.priorStage='observe_family';
  receipt.custody.backgroundPidGone=false;
}
if(mode==='bad_nonce')receipt.custodyNonce='b'.repeat(64);
let nativeProof;
const scopeCalls=[];
try {
  const child=Bun.spawn([node,'-e',`
    const {spawn}=require('node:child_process'), {once}=require('node:events');
    async function run(){
      const mode=process.env.INERT_MODE;
      if(mode==='timer'){setInterval(()=>{},1000);return;}
      const leaf=spawn(process.execPath,['-e','process.exitCode = 0'],{stdio:'ignore'});
      const [code,signal]=await once(leaf,'close');
      if(code!==0||signal){process.exitCode=65;return;}
      const line=process.env.INERT_RECEIPT+'\\n';
      if(mode==='stderr_only')process.stderr.write(line);
      else {process.stderr.write('inert stderr noise\\n');process.stdout.write(line);}
      process.exitCode=mode==='early_native'?64:43;
    }
    run().catch(()=>{process.exitCode=66});
  `],{stdin:'ignore',stdout:'pipe',stderr:'pipe',env:{PATH:process.env.PATH,INERT_MODE:mode,INERT_RECEIPT:JSON.stringify(receipt)}});
  nativeProof=await awaitNativeChild(child,nonce,mode==='timer'?100:3000);
  if(mode==='timer')assert.equal(await child.exited,137);
  throw Error('Deliberate: installed diagnostic is not ordinary acceptance');
} finally {
  const out=await settleInstaller({nativeStarted:true,nativeProof,stage:'install_native_spawn',
    detachOwned:async()=>scopeCalls.push('detach'),removeOwned:async()=>scopeCalls.push('remove'),
    verifyAbsent:async()=>{scopeCalls.push('verify');return mode!=='installer_absence';}});
  assert.deepEqual(scopeCalls,['valid','parent_recheck','installer_absence'].includes(mode)?['detach','remove','verify']:[]);
  console.log(JSON.stringify(out));
}
