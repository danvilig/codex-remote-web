import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,rename,rm,symlink,writeFile} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {bracketStockBaseline,mountPathFacts,qualifyStockBaseline,stockDetachAndReadBack,verifyMountedAt} from './stock-session.mjs';

const readout={source:'stock-initial-display-and-window',display:0,window:0};
function fakeMount() {
  const mount='/private/exact',parent={dev:7n,ino:33n},original={dev:7n,ino:32n},live={dev:8n,ino:18n};
  const facts={parent,mount:original},events=[];
  const io={
    uid:501,
    read:(name,opts)=>{
      assert.deepEqual(opts,{bigint:true});
      const info=facts[name===mount?'mount':'parent'];
      if(!info)throw Error('inert mount path unavailable');
      return {uid:501n,mode:0o700n,isDirectory:()=>true,...info};
    },
    list:()=>[],
    onReadBack:()=>events.push('returned'),
  };
  const before=mountPathFacts(mount,io);
  facts.mount=live;
  const record=verifyMountedAt(mount,before,io);
  assert.deepEqual(record.attached,[live.dev,live.ino]);
  return {mount,parent,original,live,facts,events,io,record};
}
test('one unchanged stock detach call and independent exact original path readback',async()=>{
  const f=fakeMount();
  await stockDetachAndReadBack(f.mount,'/fixed/root',f.record,async(m,root,guard)=>{
    assert.equal(m,f.mount);assert.equal(root,'/fixed/root');guard();f.events.push('stock');f.facts.mount=f.original;
  },f.io);
  assert.deepEqual(f.events,['stock','returned']);
});
test('no stock call after attached dev/inode, parent, or readability changes',async()=>{
  for(const mutation of [
    f=>{f.facts.mount={dev:9n,ino:29n};},
    f=>{f.facts.mount={...f.live,ino:f.live.ino+1n};},
    f=>{f.facts.mount=undefined;},
    f=>{f.facts.parent={...f.parent,ino:f.parent.ino+1n};},
  ]) {
    const f=fakeMount();mutation(f);
    await assert.rejects(stockDetachAndReadBack(f.mount,'root',f.record,async()=>f.events.push('stock'),f.io));
    assert.deepEqual(f.events,[]);
  }
});
test('stock failure no retry or readback from adapter; old path must reappear after success',async()=>{
  const f=fakeMount();
  await assert.rejects(stockDetachAndReadBack(f.mount,'root',f.record,async(m,r,guard)=>{
    guard();f.events.push('stock');throw Error('inert stock failure');
  },f.io),/inert stock failure/);
  assert.deepEqual(f.events,['stock']);
  for(const wrong of [f.live,{dev:7n,ino:35n}]) {
    const f=fakeMount();
    await assert.rejects(stockDetachAndReadBack(f.mount,'root',f.record,async(m,r,guard)=>{
      guard();f.events.push('stock');f.facts.mount=wrong;
    },f.io));
    assert.deepEqual(f.events,['stock','returned']);
  }
});
test('actual filesystem path validator refuses files, symlinks, nonempty and replacement',async()=>{
  const root=await mkdtemp(join(tmpdir(),'crw-inert-mount-path-'));
  try {
    const mount=join(root,'mount'),alt=join(root,'alt');
    await mkdir(mount,{mode:0o700});
    const exact=await mountPathFacts(mount);
    await writeFile(join(mount,'inert'),'inert');
    assert.throws(()=>mountPathFacts(mount));
    await rename(mount,alt);
    await symlink(alt,mount,'dir');
    assert.throws(()=>mountPathFacts(mount));
    await rm(mount);
    await writeFile(mount,'inert file');
    assert.throws(()=>mountPathFacts(mount));
    await rm(mount);
    await mkdir(mount,{mode:0o700});
    assert.notDeepEqual(await mountPathFacts(mount),exact);
  } finally {await rm(root,{recursive:true,force:true});}
});
function bracket(overrides={}) {
  const events=[];
  const initial={pid:100,window:123,state:0,web:[0,29,500,400],webkit:{uuid:'fixture'}};
  const profile={pid:initial.pid,window:initial.window};
  return {events,initial,profile,spec:{initial,profile,
    state:async()=>{events.push('state');return structuredClone(initial);},
    owner:async(s)=>{events.push('owner');assert.equal(s,initial);return structuredClone(profile);},
    capture:async(s)=>{events.push('capture');assert.equal(s,initial);return readout;},
    report:(s)=>events.push(s),...overrides}};
}
test('both stock captures are bracketed by same owner and marker-free app window',async()=>{
  const f=bracket();
  assert.deepEqual(await bracketStockBaseline(f.spec),readout);
  assert.deepEqual(f.events,['stock_initial_identity','state','owner','stock_initial_capture','capture',
    'stock_initial_identity','state','owner','stock_initial_not_reproduced']);
});
test('wrong window before no capture; replacement, moved ROI or lost ownership after no result',async()=>{
  const x=bracket();
  x.spec.state=async()=>({...x.initial,window:124});
  await assert.rejects(bracketStockBaseline(x.spec));assert.deepEqual(x.events,['stock_initial_identity']);
  for(const change of [{window:125},{pid:107},{state:1},{web:[0,51,500,400]},{webkit:{uuid:'another-runtime'}}]) {
    const f=bracket();let trials=0;
    f.spec.state=async()=>++trials===1?f.initial:{...f.initial,...change};
    await assert.rejects(bracketStockBaseline(f.spec));
    assert.equal(f.events.filter(x=>x==='capture').length,1);
    assert.equal(f.events.at(-1),'stock_initial_identity');
  }
  const f=bracket();let n=0;
  f.spec.owner=async()=>++n===1?f.profile:{pid:999,window:123};
  await assert.rejects(bracketStockBaseline(f.spec));
  assert.equal(f.events.filter(x=>x.startsWith('stock_')).at(-1),'stock_initial_identity');
});
test('only two actual zeroes, no missing, error, nonzero, bool or extra private fields',async()=>{
  for(const wrong of [undefined,{...readout,window:null},{...readout,window:false},{...readout,window:9},
    {...readout,display:'0'},{...readout,display:101},{...readout,privatePath:'/fixture/private'}]){
    assert.throws(()=>qualifyStockBaseline(wrong));
    const f=bracket({capture:async()=>wrong});
    await assert.rejects(bracketStockBaseline(f.spec));
    assert.equal(f.events.at(-1),'stock_initial_not_reproduced');
  }
  const error=bracket({capture:async()=>{throw Error('fake path raw');}});
  await assert.rejects(bracketStockBaseline(error.spec));assert.equal(error.events.at(-1),'stock_initial_capture');
});
