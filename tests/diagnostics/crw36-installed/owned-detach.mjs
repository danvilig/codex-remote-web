// Controlled test only. Never operates on an image not assigned to this fixture.
import {execFile} from 'node:child_process';
import {lstat} from 'node:fs/promises';
import {dirname} from 'node:path';

const HDI='/usr/bin/hdiutil',PL='/usr/bin/plutil';
const DEVICE=/^\/dev\/disk\d+(?:s\d+)*$/;
const BUSY=/^hdiutil: detach failed - Resource busy\s*$/m;

export class OwnedVolumeRefused extends Error {
  constructor(stage) {super('controlled volume verification refused');this.stage=stage;}
}
const reject=stage=>{throw new OwnedVolumeRefused(stage);};

export function processTool(file,args,{cwd,timeout,input}) {
  return new Promise((resolve,rejectTool)=>{
    const child=execFile(file,args,{cwd,timeout,killSignal:'SIGKILL',maxBuffer:131072,
      env:{...process.env,LC_ALL:'C',LANG:'C'}},(error,stdout,stderr)=>{
      if(error) {
        // Fixed classification uses stderr only; no message, argv or bytes escape.
        const timed=error.killed===true&&error.signal==='SIGKILL';
        const busy=!timed&&Number.isInteger(error.code)&&error.code!==0&&BUSY.test(stderr);
        rejectTool({timed,busy});
      } else resolve(stdout);
    });
    child.stdin?.on('error',()=>{}); child.stdin?.end(input);
  });
}

const fileStat=path=>lstat(path,{bigint:true});
const same=(a,b)=>a&&b&&a.dev===b.dev&&a.ino===b.ino;
const isDir=s=>s?.isDirectory()&&!s.isSymbolicLink();
function remaining(budget,cap,code) {
  try{return budget.remaining(cap);}
  catch{return reject(code);}
}

export function ownedVolumeTools({run=processTool,readStat=fileStat}={}) {
  async function checked(file,args,{cwd,budget,timeout,deadline,other,input}) {
    const available=remaining(budget,timeout,deadline);
    let value;
    try {value=await run(file,args,{cwd,timeout:available,input});}
    catch(error){return reject(error?.timed===true?deadline:other);}
    remaining(budget,Infinity,deadline);
    return value;
  }
  async function plist(text,cwd,budget,deadline,bad) {
    if(typeof text!=='string'||text.length<1||text.length>131072)return reject(bad);
    const value=await checked(PL,['-convert','json','-o','-','-'],
      {cwd,budget,timeout:2000,deadline,other:bad,input:text});
    try{return JSON.parse(value);}
    catch{return reject(bad);}
  }
  async function inspect(record,cwd,budget,deadline,bad) {
    const raw=await checked(HDI,['info','-plist'],{cwd,budget,timeout:3800,deadline,other:bad});
    const items=(await plist(raw,cwd,budget,deadline,bad))?.images;
    if(!Array.isArray(items)||items.length>64)return reject(bad);
    let ours=0,match=0,conflict=false;
    for(const img of items) {
      const es=img?.['system-entities'];
      if(!Array.isArray(es)||es.length>128||es.some(x=>!x||typeof x!=='object'))return reject(bad);
      const own=img['image-path']===record.image;
      if(own)ours++;
      for(const x of es) {
        const mp=x['mount-point'], dev=x['dev-entry'];
        if(mp===record.mount||dev===record.device) {
          if(own&&mp===record.mount&&dev===record.device)match++;
          else conflict=true;
        }
      }
    }
    let mount, parent;
    try{parent=await readStat(dirname(record.mount));}
    catch{return reject(bad);}
    if(!isDir(parent)||!same(parent,record.parent))return reject(bad);
    try{mount=await readStat(record.mount);}
    catch(error){if(error.code!=='ENOENT')return reject(bad);}
    remaining(budget,Infinity,deadline);
    if(!conflict&&ours===1&&match===1&&isDir(mount)&&same(mount,record.mounted))return 'mounted';
    if(!conflict&&ours===0&&match===0&&(!mount||(isDir(mount)&&same(mount,record.before))))return 'absent';
    return reject(bad);
  }
  return {
    async attach({image,mount,cwd,budget}) {
      let before,parent;
      try{before=await readStat(mount);parent=await readStat(dirname(mount));}
      catch{return reject('install_mount_identity');}
      if(!isDir(before)||!isDir(parent)||before.dev!==parent.dev)return reject('install_mount_identity');
      const raw=await checked(HDI,['attach','-nobrowse','-readonly','-mountpoint',mount,'-plist',image],
        {cwd,budget,timeout:25000,deadline:'install_mount',other:'install_mount'});
      const ents=(await plist(raw,cwd,budget,'install_mount_identity','install_mount_identity'))?.['system-entities'];
      if(!Array.isArray(ents)||ents.length>128)return reject('install_mount_identity');
      const rows=ents.filter(x=>x?.['mount-point']===mount);
      const device=rows[0]?.['dev-entry'];
      if(rows.length!==1||typeof device!=='string'||!DEVICE.test(device))return reject('install_mount_identity');
      let mounted;
      try{mounted=await readStat(mount);}
      catch{return reject('install_mount_identity');}
      if(!isDir(mounted)||mounted.dev===before.dev)return reject('install_mount_identity');
      const record={image,mount,device,before,parent,mounted};
      if(await inspect(record,cwd,budget,'install_mount_identity','install_mount_identity')!=='mounted')
        return reject('install_mount_identity');
      return record;
    },
    async detach({record,cwd,budget,cleanup=false}) {
      const prefix=cleanup?'installer_detach':'install_detach';
      const deadline=prefix+'_deadline',bad=prefix+'_absence';
      if(!record||!DEVICE.test(record.device||''))return reject(bad);
      for(let retry=0;;retry++) {
        if(await inspect(record,cwd,budget,deadline,bad)==='absent')return true;
        const timeout=remaining(budget,7000,deadline);
        try{await run(HDI,['detach',record.mount],{cwd,timeout});}
        catch(error) {
          if(error?.timed===true)return reject(deadline);
          if(error?.busy!==true)return reject(prefix+'_nonbusy');
          if(retry===5)return reject(prefix+'_busy_exhausted');
          // Same Resource-busy-only retry count and backoff as stock.
          try{await budget.pause(1000*(retry+1));}
          catch{return reject(deadline);}
          continue;
        }
        if(await inspect(record,cwd,budget,deadline,bad)!=='absent')return reject(bad);
        return true;
      }
    },
  };
}
