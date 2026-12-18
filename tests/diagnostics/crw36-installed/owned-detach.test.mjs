import assert from 'node:assert/strict';
import {test} from 'node:test';
import {mkdtempSync,renameSync,rmSync,writeFileSync,readFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,dirname} from 'node:path';
import {ownedVolumeTools,processTool} from './owned-detach.mjs';

const stubCode=`#!/usr/bin/env node
const fs=require('node:fs');
const root=__dirname, p=root+'/state.json', s=JSON.parse(fs.readFileSync(p));
const a=process.argv.slice(2), op=a[0];
function persist(){fs.writeFileSync(p,JSON.stringify(s));}
function fail(msg,code){if(msg)process.stderr.write(msg+'\\n');process.exitCode=code;}
function asXML(v){
 const esc=x=>x.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
 if(Array.isArray(v))return '<array>'+v.map(asXML).join('')+'</array>';
 if(typeof v==='object')return '<dict>'+Object.entries(v).map(([k,x])=>'<key>'+esc(k)+'</key>'+asXML(x)).join('')+'</dict>';
 return '<string>'+esc(v)+'</string>';
}
function report(obj){process.stdout.write('<?xml version="1.0"?><plist version="1.0">'+asXML(obj)+'</plist>');}
const entity={'dev-entry':s.device,'mount-point':s.mount};
if(op==='attach'){
 if(JSON.stringify(a)!==JSON.stringify(['attach','-nobrowse','-readonly','-mountpoint',s.mount,'-plist',s.image])) {fail('bad inert args',2);}
 else {s.live=true;persist();report({'system-entities':[entity]});}
} else if(op==='info'){
 if(a.length!==2||a[1]!=='-plist')fail('bad inert args',2);
 else report({images:[{'image-path':'/unrelated/never-operate.dmg','system-entities':[{'dev-entry':'/dev/disk99s9','mount-point':'/Volumes/unrelated'}]},
    ...(s.live?[{'image-path':s.image,'system-entities':[entity]}]:[])]});
} else if(op==='detach'){
 if(a.length!==2||a[1]!==s.mount)fail('refused unexpected target or force',2);
 else{
  s.calls++;persist();
  if(s.mode==='nonbusy'){process.stdout.write('hdiutil: detach failed - Resource busy\\n');fail('hdiutil: detach failed - Operation not permitted',13);}
  else if(s.mode==='busy_once'&&s.calls===1||s.mode==='always_busy')fail('hdiutil: detach failed - Resource busy',16);
  else if(s.mode==='hang')setTimeout(()=>{},1000);
  else if(s.mode!=='sticky') {s.live=false;persist();}
 }
} else fail('refused operation',2);
`;

function fixture(mode) {
 const tmp=mkdtempSync(join(tmpdir(),'crw-hdiutil-inert-'));
 const statePath=join(tmp,'state.json'), tool=join(tmp,'hdiutil');
 const mount=join(tmp,'not-mounted'), image=join(tmp,'nonexistent.dmg');
 writeFileSync(tool,stubCode,{mode:0o700});
 const save=v=>writeFileSync(statePath,JSON.stringify(v));
 const state=()=>JSON.parse(readFileSync(statePath,'utf8'));
 save({mode,mount,image,device:'/dev/disk10s1',live:false,calls:0});
 const pauses=[];
 let elapsed=0,limit=60000;
 const budget={remaining(cap){const r=Math.min(cap,limit-elapsed);if(!(r>0))throw Error();return r;},
               async pause(ms){if(limit-elapsed<ms)throw Error();pauses.push(ms);elapsed+=ms;}};
 const dir=(dev,ino)=>({dev,ino,isDirectory:()=>true,isSymbolicLink:()=>false});
 const tools=ownedVolumeTools({
   run(file,args,opt){
     const cap=mode==='hang'&&args[0]==='detach'?{...opt,timeout:100}:opt;
     return processTool(file==='/usr/bin/hdiutil'?tool:file,args,cap);
   },
   async readStat(f) {
     assert(f===mount||f===dirname(mount));
     if(f===dirname(mount))return dir(1n,3n);
     const current=state();
     if(current.mode==='stale_registry'&&current.calls>0)return dir(2n,7n);
     return current.live?dir(2n,7n):dir(1n,9n);
   },
 });
 return {state,save,pauses,setLimit(l){limit=l;},
   async attach(){return tools.attach({image,mount,cwd:tmp,budget});},
   async detach(record,cleanup=false){return tools.detach({record,cwd:tmp,budget,cleanup});},
   close(){rmSync(tmp,{force:true,recursive:true});}};
}

test('actual hdiutil seam retries only stderr busy and reads detached independent registry plus directory',async()=>{
 const f=fixture('busy_once');
 try {
  const record=await f.attach();
  assert.equal(record.device,'/dev/disk10s1');
  assert.equal(await f.detach(record),true);
  assert.deepEqual(f.pauses,[1000]);
  assert.equal(f.state().calls,2);
  assert.equal(f.state().live,false);
  assert.equal(await f.detach(record,true),true); // verified absence, no cleanup detach
  assert.equal(f.state().calls,2);
 } finally {f.close();}
});

test('nonbusy, actual timed tool and apparently successful but sticky attach never permit native',async()=>{
 for(const [mode,stage] of [['nonbusy','install_detach_nonbusy'],['hang','install_detach_deadline'],['sticky','install_detach_absence'],['stale_registry','install_detach_absence']]){
  const f=fixture(mode);
  try {
   const record=await f.attach();
   await assert.rejects(f.detach(record),e=>e.stage===stage&&!e.message.includes(f.state().mount));
   assert.deepEqual(f.pauses,[]);
   assert.equal(f.state().calls,1);
  } finally {f.close();}
 }
});

test('changed mounted identifier is never detached, even during owner cleanup',async()=>{
 const f=fixture('busy_once');
 try {
  const record=await f.attach();
  f.save({...f.state(),device:'/dev/disk11s1'});
  await assert.rejects(f.detach(record,true),e=>e.stage==='installer_detach_absence');
  assert.equal(f.state().calls,0);
 } finally {f.close();}
});

test('six busy attempts, stock delay sequence; remaining deadline forbids next attempt',async()=>{
 for(const cutoff of [false,true]) {
  const f=fixture('always_busy');
  try {
   const record=await f.attach();
   if(cutoff)f.setLimit(900);
   await assert.rejects(f.detach(record),e=>e.stage===(cutoff?'install_detach_deadline':'install_detach_busy_exhausted'));
   assert.deepEqual(f.pauses,cutoff?[]:[1000,2000,3000,4000,5000]);
   assert.equal(f.state().calls,cutoff?1:6);
  } finally {f.close();}
 }
});
