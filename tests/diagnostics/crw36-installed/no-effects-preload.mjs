// Inert direct-entry test observer. Never invoke any intercepted host operation.
import fs from 'node:fs';
import net from 'node:net';
import child from 'node:child_process';
import { syncBuiltinESMExports } from 'node:module';
const seen={port:0,file:0,spawn:0,compiler:0,readOnly:0};
const block=key=>(()=>{seen[key]++;throw new Error('inert host operation blocked');});
for(const name of ['mkdtemp','mkdir','cp','writeFile','rm'])fs.promises[name]=block('file');
fs.mkdirSync=block('file');
net.createServer=block('port');
child.spawn=block('spawn');
child.execFile=(file,args,options,done)=>{
  if (file==='/usr/bin/git' && args.join(' ')==='rev-parse HEAD^') {
    seen.readOnly++;
    queueMicrotask(()=>done(null,{stdout:'bd0d6cf89dc01f578b50a0f3b4f1f1bfd8d28faa\n'}));
    return {};
  }
  if (file==='/usr/bin/sw_vers' && args.join(' ')==='-productVersion') {
    seen.readOnly++;
    queueMicrotask(()=>done(null,{stdout:'0.0.0\n'}));
    return {};
  }
  return block('compiler')();
};
syncBuiltinESMExports();
process.on('exit',()=>process.stdout.write(JSON.stringify(seen)+'\n'));
