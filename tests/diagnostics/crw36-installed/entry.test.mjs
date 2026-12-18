import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {Deadline} from './budget.mjs';
import {safeChildReceipt} from './observe.mjs';

const preload=fileURLToPath(new URL('./no-effects-preload.mjs',import.meta.url));
const native=fileURLToPath(new URL('../../browser/macos-native.e2e.mjs',import.meta.url));
const ordinary={
  PATH:process.env.PATH,
  CRW36_LOCAL_DRIVER_ENABLE:'installed-window-controlled',
  CODEX_WEBUI_DESKTOP_EXECUTABLE:'/not-a-real-mac-app/path/credential-sentinel',
};
const likeCI={
  GITHUB_ACTIONS:'true',RUNNER_ENVIRONMENT:'github-hosted',RUNNER_OS:'macOS',RUNNER_ARCH:'ARM64',
  GITHUB_REPOSITORY:'danvilig/codex-remote-web',GITHUB_ACTOR:'danvilig',
  GITHUB_REF:'refs/heads/codex/crw36-owner-stock-portable-custody',GITHUB_EVENT_NAME:'push',
  GITHUB_JOB:'installed_owner_b_only_once',GITHUB_RUN_ATTEMPT:'1',
  GITHUB_WORKFLOW_REF:'danvilig/codex-remote-web/.github/workflows/crw36-owner-b-only.yml@refs/heads/codex/crw36-owner-stock-portable-custody',
};
function denied(env,readOnly) {
  const ran=spawnSync(process.execPath,['--import',preload,native],{
    env:{...ordinary,...env},encoding:'utf8',timeout:4000,
  });
  assert.equal(ran.status,64,ran.stderr);
  const [out,count]=ran.stdout.trim().split('\n').map(JSON.parse);
  assert.deepEqual(out,{state:'unstaged_or_unqualified_installed_entry',diagnosticOnly:true,productAcceptance:false,diagnosticStage:'native_input'});
  assert.deepEqual(count,{port:0,file:0,spawn:0,compiler:0,readOnly});
  assert(!ran.stdout.includes('credential-sentinel')&&!ran.stderr.includes('credential-sentinel'));
}
test('actual direct opt-in on local environment has zero resource side effects',()=>denied({},0));
test('actual direct opt-in with wrong owner has zero resource side effects',()=>denied({...likeCI,GITHUB_ACTOR:'wrong-owner'},0));
test('like hosted flags but wrong guest reaches only two preflight reads',{skip:process.platform!=='darwin'||process.getuid?.()===0},
  ()=>denied(likeCI,2));

test('remaining caps work, and a consumed budget cannot start another operation',async()=>{
  let n=100, starts=0;
  const end=Deadline.after(40,()=>n);
  const stage=end.sub(25);
  n=112;
  assert.equal(stage.remaining(50),13);
  await stage.io(()=>{starts++; return 1;});
  n=125;
  await assert.rejects(stage.io(()=>{starts++;}));
  assert.equal(starts,1);
  assert.equal(end.remaining(),15);
});
test('hard cleanup reserve never expands the global cutoff',async()=>{
  let n=10;
  const work=Deadline.after(50,()=>n);
  const cleanup=new Deadline(work.endMs+20,work.now);
  n=59;
  assert.equal(work.remaining(),1);
  assert.equal(cleanup.sub(8).remaining(),8);
  n=65;
  assert.throws(()=>work.remaining());
  assert.equal(cleanup.sub(8).remaining(),8);
  n=77;
  assert.equal(cleanup.sub(8).remaining(),3);
  n=80;
  assert.throws(()=>cleanup.sub(8));
});
test('unbounded native exit and untrusted error strings cannot become acceptance',()=>{
 const leaked='account/token/path-not-for-logs';
 assert.deepEqual(safeChildReceipt({exitCode:0,message:leaked}),
   {state:'installed_child_execution_unqualified',diagnosticOnly:true,productAcceptance:false});
 const raw=JSON.stringify({state:'capture_or_identity_unqualified',diagnosticOnly:true,productAcceptance:false,path:leaked});
 assert.deepEqual(safeChildReceipt({exitCode:43,message:raw}),
   {state:'capture_or_identity_unqualified',diagnosticOnly:true,productAcceptance:false});
});
