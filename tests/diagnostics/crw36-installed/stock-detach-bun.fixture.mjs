// Requires test-provided exact inert hdiutil on PATH, not the real utility.
import assert from 'node:assert/strict';
import {lstatSync,readFileSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {detachMacVolume} from '../../../scripts/macos-dmg.ts';
import {mountPathFacts,stockDetachAndReadBack,verifyMountedAt} from './stock-session.mjs';
const root=process.argv[2];
const mount=join(root,'mount');
const fake=join(root,'hdiutil');
assert.equal(Bun.which('hdiutil'),fake);
assert(lstatSync(join(root,'inert-fixture')).isFile());
const state=join(root,'state');
const io={read:(path,options)=>{
  const x=lstatSync(path,options), status=readFileSync(state,'utf8');
  if(path===mount&&status==='unknown')throw Error('inert mount identity unreadable');
  if(path===mount&&status==='attached')return Object.assign(x,{dev:x.dev+1n,ino:x.ino+2n});
  if(path===mount&&(status==='replacement'||status==='parent_changed'))return Object.assign(x,{dev:x.dev+1n,ino:x.ino+(status==='replacement'?3n:2n)});
  if(path===root&&status==='parent_changed')return Object.assign(x,{ino:x.ino+4n});
  return x;
}};
writeFileSync(state,'original');
const id=mountPathFacts(mount,io);
writeFileSync(state,'attached');
const record=verifyMountedAt(mount,id,io);
if(process.env.CRW_INERT_MODE==='before')writeFileSync(state,'replacement');
if(process.env.CRW_INERT_MODE==='unknown')writeFileSync(state,'unknown');
try {
  await stockDetachAndReadBack(mount,root,record,detachMacVolume,io);
  console.log('inert-stock-detach-settled');
} catch {
  console.log('inert-stock-detach-unqualified');
  process.exitCode=64;
}
