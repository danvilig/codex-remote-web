import {safeChildReceipt} from './observe.mjs';

const policy=(state)=>({state,diagnosticOnly:true,productAcceptance:false});
const bytesLimit=8192;
const invalid=()=>({settlement:'unknown',receipt:policy('installed_child_execution_unqualified')});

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
  if(exitCode!==43||(typeof nonce!=='string'||!/^[a-f0-9]{64}$/.test(nonce))||typeof wire!=='string'||wire.length>bytesLimit)return invalid();
  const lines=wire.trim().split('\n');
  if(lines.length!==1)return invalid();
  let receipt; try { receipt=JSON.parse(lines[0]); } catch {return invalid();}
  if(receipt?.custodyNonce!==nonce||receipt.diagnosticOnly!==true||receipt.productAcceptance!==false)return invalid();
  const clean=safeChildReceipt({exitCode,message:lines[0]});
  if(clean.state==='installed_child_execution_unqualified')return invalid();
  const proof=receipt.custody;
  const own=proof?.nodeScope==='direct-stdio-child'&&proof?.launchAttempted===true&&proof?.appExited===true&&
    proof?.helperPidGone===true&&proof?.backgroundPidGone===true&&proof?.descriptorAbsent===true&&proof?.homeAbsent===true;
  if(own&&!clean.state.endsWith('_unconfirmed'))return {settlement:'verified',receipt:clean};
  const notStarted=proof?.nodeScope==='direct-stdio-child'&&proof?.launchAttempted===false&&proof?.appExited===false&&
    proof?.helperPidGone===false&&proof?.backgroundPidGone===false&&proof?.descriptorAbsent===false&&proof?.homeAbsent===true;
  if(notStarted&&clean.state==='installed_observation_unqualified')return {settlement:'never-started',receipt:clean};
  return invalid();
}

export async function awaitNativeChild(child,nonce,maxMs) {
  if(!(Number.isInteger(maxMs)&&maxMs>0))return invalid();
  let timer;
  const exited=Promise.all([child.exited,readChild(child.stdout,bytesLimit,true),readChild(child.stderr,bytesLimit,false)])
    .then(([code,out,err])=>out.overflow||err.overflow?invalid():provedNativeExit(code,out.text,nonce),invalid);
  const time=new Promise(resolve=>{
    timer=setTimeout(()=>{
      // Signal only the exact immediate wrapper. Not proof its product or
      // gateway exited. Do not wait on inherited pipes before quarantining.
      try {child.kill('SIGKILL');} catch {}
      resolve(invalid());
    },maxMs);
  });
  try {return await Promise.race([exited,time]);}
  finally {clearTimeout(timer);}
}

export async function settleInstaller({nativeStarted=false,nativeProof,attachUnsettled=false,
  copyUnsettled=false,portableUnsettled=false,detachOwned,removeOwned,verifyAbsent}={}) {
  if(attachUnsettled||copyUnsettled||portableUnsettled||
    (nativeStarted&&!['verified','never-started'].includes(nativeProof?.settlement))) {
    return policy('installer_scope_quarantined_unconfirmed');
  }
  try {
    await detachOwned();
    await removeOwned();
    if(await verifyAbsent()!==true)throw new Error('installer root absence unconfirmed');
  } catch {return policy('installer_cleanup_unconfirmed');}
  if(nativeStarted&&nativeProof?.settlement==='verified')return nativeProof.receipt;
  return policy('installed_observation_unqualified');
}
