import {safeChildReceipt} from './observe.mjs';
import {annotate, knownInstallerStage, knownNativeStage} from './stages.mjs';

const policy=(state)=>({state,diagnosticOnly:true,productAcceptance:false});
const bytesLimit=8192;
const invalid=(stage,prior)=>({settlement:'unknown',receipt:policy('installed_child_execution_unqualified'),
  ...(stage?{diagnosticStage:stage}:{}),...(knownNativeStage(prior)&&prior!=='native_qualified'?{priorStage:prior}:{})});

async function readChild(stream, cap, text) {
  if(!stream)return {overflow:true,text:''};
  let size=0;
  const parts=[];
  for await(const value of stream) {
    const chunk=Buffer.from(value);
    size+=chunk.length;
    if(size>cap)return {overflow:true,text:''};
    if(text)parts.push(chunk);
  }
  return {overflow:false,text:Buffer.concat(parts).toString('utf8')};
}

export function provedNativeExit(exitCode, wire, nonce) {
  if(typeof nonce!=='string'||!/^[a-f0-9]{64}$/.test(nonce))return invalid('native_nonce_receipt');
  if(typeof wire!=='string'||wire.length>bytesLimit)return invalid('native_wire');
  const lines=wire.trim().split('\n');
  if(lines.length!==1)return invalid('native_wire');
  let receipt; try { receipt=JSON.parse(lines[0]); } catch {return invalid(exitCode===43?'native_wire':'native_exit');}
  const stage=knownNativeStage(receipt?.diagnosticStage)?receipt.diagnosticStage:undefined;
  if(receipt?.custodyNonce!==nonce||receipt.diagnosticOnly!==true||receipt.productAcceptance!==false)return invalid('native_nonce_receipt');
  if(exitCode!==43) {
    // No result elevation: preserve the fixed diagnostic stage of an exact
    // matching preflight refusal for the outer installer, not any proof.
    return invalid(exitCode===64&&receipt.state==='unstaged_or_unqualified_installed_entry'&&stage?stage:'native_exit');
  }
  const clean=safeChildReceipt({exitCode,message:lines[0]});
  if(clean.state==='installed_child_execution_unqualified')return invalid('native_receipt_shape');
  const proof=receipt.custody;
  const own=proof?.nodeScope==='direct-stdio-child'&&proof?.launchAttempted===true&&proof?.appExited===true&&
    proof?.helperPidGone===true&&proof?.backgroundPidGone===true&&proof?.descriptorAbsent===true&&proof?.homeAbsent===true;
  if(own&&!clean.state.endsWith('_unconfirmed'))return {settlement:'verified',receipt:clean,diagnosticStage:stage};
  const notStarted=proof?.nodeScope==='direct-stdio-child'&&proof?.launchAttempted===false&&proof?.appExited===false&&
    proof?.helperPidGone===false&&proof?.backgroundPidGone===false&&proof?.descriptorAbsent===false&&proof?.homeAbsent===true;
  if(notStarted&&clean.state==='installed_observation_unqualified')return {settlement:'never-started',receipt:clean,diagnosticStage:stage};
  return invalid(stage?.startsWith('cleanup_')||stage==='marker_restore'||stage==='raw_cleanup'||stage==='stock_initial_scratch_unconfirmed'?stage:'native_fixture_settlement',
    receipt.priorStage??stage);
}

export async function awaitNativeChild(child,nonce,maxMs) {
  if(!(Number.isInteger(maxMs)&&maxMs>0))return invalid('native_budget');
  let timer;
  const exited=Promise.all([child.exited,readChild(child.stdout,bytesLimit,true),readChild(child.stderr,bytesLimit,false)])
    .then(([code,out,err])=>out.overflow?invalid('native_stdout_overflow'):
      err.overflow?invalid('native_stderr_overflow'):provedNativeExit(code,out.text,nonce),
    ()=>invalid('native_pipe_error'));
  const time=new Promise(resolve=>{
    timer=setTimeout(()=>{
      // Signal only the exact immediate wrapper. Not proof its product or
      // gateway exited. Do not wait on inherited pipes before quarantining.
      try {child.kill('SIGKILL');} catch {}
      resolve(invalid('native_timeout'));
    },maxMs);
  });
  try {return await Promise.race([exited,time]);}
  finally {clearTimeout(timer);}
}

export async function settleInstaller({nativeStarted=false,nativeProof,attachUnsettled=false,
  copyUnsettled=false,portableUnsettled=false,detachOwned,removeOwned,verifyAbsent,stage}={}) {
  const reported=(value,at,prior)=>annotate(value,stage!==undefined,at,prior);
  if(attachUnsettled||copyUnsettled||portableUnsettled||
    (nativeStarted&&!['verified','never-started'].includes(nativeProof?.settlement))) {
    return reported(policy('installer_scope_quarantined_unconfirmed'),nativeProof?.diagnosticStage||stage,nativeProof?.priorStage);
  }
  let cleanupAt='installer_detach';
  try {
    await detachOwned();
    cleanupAt='installer_remove';
    await removeOwned();
    cleanupAt='installer_absence';
    if(await verifyAbsent()!==true)throw new Error('installer root absence unconfirmed');
  } catch(error) {
    const at=cleanupAt==='installer_detach'&&knownInstallerStage(error?.stage)&&error.stage.startsWith('installer_detach_')?error.stage:cleanupAt;
    return reported(policy('installer_cleanup_unconfirmed'),at,nativeProof?.diagnosticStage||stage);
  }
  if(nativeStarted&&nativeProof?.settlement==='verified')return reported(nativeProof.receipt,nativeProof.diagnosticStage);
  return reported(policy('installed_observation_unqualified'),nativeProof?.diagnosticStage||stage);
}
