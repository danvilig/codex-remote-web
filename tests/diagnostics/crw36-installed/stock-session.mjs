// Opt-in-only checks around stock installation and its first visible sample.
// No mount/capture command is started by importing this module.
import assert from 'node:assert/strict';
import {lstatSync,readdirSync} from 'node:fs';
import {dirname} from 'node:path';
import {isDeepStrictEqual as equal} from 'node:util';

function directory(path,read) {
  const x=read(path,{bigint:true});
  assert(x.isDirectory());
  return x;
}
const id=x=>[x.dev,x.ino];
function privateDirectory(path,read,uid) {
  const x=directory(path,read);
  assert(x.uid===BigInt(uid)&&(x.mode&0o077n)===0n);
  return id(x);
}
export function mountPathFacts(mount,{read=lstatSync,list=readdirSync,uid=process.getuid()}={}) {
  const parentPath=dirname(mount);
  const parent=privateDirectory(parentPath,read,uid);
  const original=privateDirectory(mount,read,uid);
  assert(list(mount).length===0);
  assert.deepEqual(privateDirectory(mount,read,uid),original);
  assert.deepEqual(privateDirectory(parentPath,read,uid),parent);
  return {mount,parent,original};
}
function mountedPath(mount,before,{read=lstatSync,uid=process.getuid()}={}) {
  assert.equal(mount,before.mount);
  const parentPath=dirname(mount);
  assert.deepEqual(privateDirectory(parentPath,read,uid),before.parent);
  const now=id(directory(mount,read));
  assert(now[0]!==before.original[0]);
  assert.deepEqual(privateDirectory(parentPath,read,uid),before.parent);
  return now;
}
export function verifyMountedAt(mount,before,options) {
  return {...before,attached:mountedPath(mount,before,options)};
}
export async function stockDetachAndReadBack(mount,root,before,detach,{onReadBack=()=>{},onGuard=()=>{},...options}={}) {
  const guard=()=>{
    onGuard(false);
    assert.deepEqual(mountedPath(mount,before,options),before.attached);
    onGuard(true);
  };
  let guarded=false;
  guard(); // refuse replacement before even entering the stock helper
  // Only this opt-in passes a synchronous check immediately before each
  // stock hdiutil spawn (including busy retries). No independent retry,
  // force, different timeout, or broad volume lookup is added here.
  await detach(mount,root,()=>{guard();guarded=true;});
  assert(guarded);
  onReadBack();
  const {attached,...expected}=before;
  assert.deepEqual(mountPathFacts(mount,options),expected);
}
export function qualifyStockBaseline(row) {
  assert(row&&Object.keys(row).sort().join(',')==='display,source,window'&&
    row.source==='stock-initial-display-and-window'&&row.display===0&&row.window===0);
  return {source:row.source,display:0,window:0};
}
export async function bracketStockBaseline({initial,profile,state,owner,capture,report}) {
  report('stock_initial_identity');
  assert(initial.state===0&&equal(await state(),initial)&&equal(await owner(initial),profile));
  report('stock_initial_capture');
  const row=await capture(initial);
  report('stock_initial_identity');
  assert(equal(await state(),initial)&&equal(await owner(initial),profile));
  report('stock_initial_not_reproduced');
  return qualifyStockBaseline(row);
}
