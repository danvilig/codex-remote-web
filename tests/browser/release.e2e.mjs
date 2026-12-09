import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, existsSync, realpathSync, copyFileSync, mkdirSync, writeFileSync, symlinkSync, openSync, closeSync } from 'node:fs';
import { rm } from 'node:fs/promises';
import { join, delimiter, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { createServer } from 'node:net';
import { randomUUID, createHash } from 'node:crypto';
import WebSocket from 'ws';
import { root } from '../helpers/browser-runtime.mjs';
import { portableTarget } from '../../scripts/distribution.ts';
import { documentationImages } from '../../scripts/documentation-assets.ts';

const fixture = mkdtempSync(join(tmpdir(), 'crw-package-test-'));
const home = join(fixture, 'home'), project = join(fixture, 'project');
mkdirSync(home); mkdirSync(project);
writeFileSync(join(project, 'visible.txt'), 'PACKAGED_PROJECT_FILE');
const pkg = JSON.parse(readFileSync(join(root,'package.json'),'utf8'));
const name = `${pkg.name}-${pkg.version}`;
const target = portableTarget();
const windows = process.platform === 'win32';
const archive = join(fixture, 'releases', `${name}.${process.argv.includes('--portable') ? target.extension : 'tar.gz'}`);
const portable = process.argv.includes('--portable');
const fixtureRemoval = { recursive: true, force: true, maxRetries: 12, retryDelay: 100 };
async function run(args, cwd = root, extraEnv = {}) { const child = Bun.spawn(args,{cwd,env:{...process.env,...extraEnv},stdout:'pipe',stderr:'pipe'});const [out,error,code]=await Promise.all([new Response(child.stdout).text(),new Response(child.stderr).text(),child.exited]);assert.equal(code,0,`${args[0]} failed: ${error.slice(-3000)}`);return out; }
let server, setup, serverLog, setupError;
function launchGateway(executable, env) {
  return Bun.spawn([executable], {
    cwd: fixture, env: { ...env, CODEX_WEBUI_DESKTOP_PIPE_PARENT: '1' },
    stdin: 'pipe', stdout: 'pipe', stderr: 'pipe',
  });
}
async function stopGateway(child) {
  const deadline = setTimeout(() => child.kill('SIGKILL'), 10_000);
  try {
    child.stdin.end();
    return await child.exited;
  } finally { clearTimeout(deadline); }
}
try {
  const supplied = portable ? process.env.CODEX_WEBUI_PORTABLE_ARCHIVE : process.env.CODEX_WEBUI_RELEASE_ARCHIVE;
  if (supplied) {
    // Validate the exact immutable candidate, not a newly generated substitute.
    mkdirSync(join(fixture, 'releases'));
    copyFileSync(supplied, archive);
    copyFileSync(supplied + '.sha256', archive + '.sha256');
  } else {
    const built = JSON.parse((await run(['bun',portable?'scripts/standalone.ts':'scripts/release.ts','--allow-dirty','--output-dir',join(fixture,'releases')])).trim().split('\n').at(-1));
    if (portable) { copyFileSync(built.archive, archive); copyFileSync(built.archive+'.sha256',archive+'.sha256'); }
  }
  const digest = createHash('sha256').update(readFileSync(archive)).digest('hex'); assert.ok(readFileSync(`${archive}.sha256`,'utf8').startsWith(digest));
  const listing = (await run(['tar','-tf',archive])).replaceAll('\r\n','\n');
  for (const internal of ['docs/images/README.md', 'scripts/capture-docs.ts', 'tests/browser/readme-screenshot.mjs', 'tests/fixtures/showcase-codex.mjs']) assert.equal(listing.includes(`/${internal}`),false,`Internal documentation tooling leaked into archive: ${internal}`);
  assert.equal(/\/(?:src|tests|history|\.artifacts|\.git)\//.test(listing),false);
  for (const line of listing.split('\n').filter(path=>path.includes('/node_modules/'))) assert.match(line,/\/node_modules\/(?:$|katex\/(?:$|dist\/(?:$|katex\.min\.css$|fonts\/(?:$|[^/]+\.woff2$)))|@xterm\/(?:$|xterm\/(?:$|css\/(?:$|xterm\.css$))))/);
  assert.equal(listing.split('\n').some(path=>path.endsWith('/.env')),false);
  assert.equal(/codex-app-icon|codex-motion|overview\.png/.test(listing),false);
  await run(['tar','-xf',archive,'-C',fixture]);
  const unpacked = process.env.CODEX_WEBUI_INSTALLED_DIRECTORY || join(fixture,name);
  for (const readme of ['README.md', 'README-zh.md']) assert.equal(readFileSync(join(unpacked,readme),'utf8'),readFileSync(join(root,readme),'utf8'),`Bilingual README missing or changed: ${readme}`);
  for (const image of documentationImages) assert.deepEqual(readFileSync(join(unpacked,image)),readFileSync(join(root,image)),`README image missing or changed in archive: ${image}`);
  const manifest=JSON.parse(readFileSync(join(unpacked,'release.json'),'utf8'));assert.equal(manifest.version,pkg.version);
  assert.equal(manifest.desktopRuntime,'native-go','Archive must use the lightweight native gateway');
  if (existsSync(join(root,'SOURCE_PROVENANCE.json'))) {
    const provenance=JSON.parse(readFileSync(join(root,'SOURCE_PROVENANCE.json'),'utf8'));
    assert.equal(manifest.source,'public-snapshot');assert.equal(manifest.developmentCommit,provenance.developmentCommit);
    assert.equal(manifest.commit,(await run(['git','rev-parse','HEAD'])).trim());
    assert.deepEqual(JSON.parse(readFileSync(join(unpacked,'SOURCE_PROVENANCE.json'),'utf8')),provenance);
  }
  function scan(directory) { for(const entry of readdirSync(directory,{withFileTypes:true})) { const path=join(directory,entry.name);if(entry.isDirectory())scan(path);else { const bytes=readFileSync(path);if(path===join(unpacked,target.executable))continue;const data=bytes.toString('utf8');assert.equal(/\/home\/ubuntu|M11\.9434 0\.430908|assets\/codex-motion|lottie-web/.test(data),false,`Private/extracted material in ${entry.name}`); } } }
  scan(unpacked);
  const inventory=JSON.parse(readFileSync(join(unpacked,'third-party/dependencies.json'),'utf8'));
  assert.ok(inventory.length>10);
  const purifier=inventory.find(item=>item.name==='dompurify');assert.equal(purifier.version,pkg.dependencies.dompurify);
  assert.ok(purifier.notices.some(path=>/LICENSE$/i.test(path)));
  assert.match(readFileSync(join(unpacked,purifier.notices.find(path=>/LICENSE$/i.test(path))),'utf8'),/Apache License/);
  assert.equal(inventory.find(item=>item.name==='katex').version,'0.18.2');
  // Node runs the external fixture only; the archive cannot use it on PATH.
  const nodePath=realpathSync(Bun.which('node'));
  const executable=join(unpacked,target.executable);
  assert.equal(manifest.platform,process.platform);assert.equal(manifest.distribution,portable?'portable':'deployment');assert.equal(manifest.arch,process.arch);assert.equal(manifest.runtimeIncluded,false);
  assert.match(await run([executable,'--version'],fixture),new RegExp(pkg.version.replaceAll('.','\\.')));
  assert.match(await run([executable,'--help'],fixture),/Usage: codex-remote-web/);
  assert.equal(existsSync(join(unpacked,'runtime')),false,'Go app must omit JavaScript runtimes');
  assert.equal(existsSync(join(unpacked,'dist')),false,'Go app must omit JavaScript server and workers');
  assert.equal(existsSync(join(unpacked,'node_modules/node-pty')),false);
  assert.match(manifest.goVersion,/^\d+\.\d+\.\d+$/);
  assert.match(readFileSync(join(unpacked,'native-licenses/GO-LICENSE'),'utf8'),/The Go Authors/);
  for (const name of ['creack-pty.txt','gorilla-websocket.txt','golang-x-crypto.txt','golang-x-sys.txt']) assert.ok(existsSync(join(unpacked,'native-licenses',name)),name);
  const port = await new Promise(resolve=>{const probe=createServer();probe.listen(0,'127.0.0.1',()=>{const value=probe.address().port;probe.close(()=>resolve(value));});});
  const quickBin=join(fixture,'quick-bin');mkdirSync(quickBin);
  copyFileSync(join(root,'tests/fixtures/quick-cloudflared.mjs'),join(quickBin,'quick-cloudflared.mjs'));
  copyFileSync(join(root,'tests/fixtures/product-demo.mjs'),join(quickBin,'product-demo.mjs'));
  const quickPort=await new Promise(resolve=>{const probe=createServer();probe.listen(0,'127.0.0.1',()=>{const value=probe.address().port;probe.close(()=>resolve(value));});});
  writeFileSync(join(quickBin,'quick-fixture.json'),JSON.stringify({port:quickPort,state:join(fixture,'quick-state.json')}));
  const connectorFixture = join(quickBin, windows ? 'cloudflared.exe' : 'cloudflared');
  if (windows) {
    await run(['bun','build',join(quickBin,'quick-cloudflared.mjs'),'--compile','--outfile',connectorFixture]);
    assert.match(await run([connectorFixture,'tunnel','--help'],fixture), /--allowed-mail/);
  }
  else writeFileSync(join(quickBin,'cloudflared'),`#!/bin/sh\nexec '${nodePath.replaceAll("'","'\\''")}' '${join(quickBin,'quick-cloudflared.mjs').replaceAll("'","'\\''")}' "$@"\n`,{mode:0o700});
  const poisonLog=join(fixture,'unexpected-runtime');
  if (!windows) {
    copyFileSync(join(root,'tests/fixtures/codex'),join(quickBin,'codex-fixture.mjs'));
    writeFileSync(join(quickBin,'codex'),`#!/bin/sh\nexec '${nodePath.replaceAll("'","'\\''")}' '${join(quickBin,'codex-fixture.mjs').replaceAll("'","'\\''")}' "$@"\n`,{mode:0o700});
    for (const tool of ['bun','node','npm','npx','cc','gcc','g++','make','python3']) writeFileSync(join(quickBin,tool),`#!/bin/sh\nprintf '%s\\n' '${tool}' >> '${poisonLog}'\nexit 91\n`,{mode:0o700});
    symlinkSync(Bun.which('git'),join(quickBin,'git'));
  }
  if (windows) {
    const cli = join(quickBin,'codex-fixture.mjs');
    copyFileSync(join(root,'tests/fixtures/codex'),cli);
    await run(['bun','build',cli,'--compile','--outfile',join(quickBin,'codex.exe')]);
    for (const tool of ['node','bun','npm','npx','cl','python']) writeFileSync(join(quickBin,tool+'.cmd'),`@echo off\r\necho ${tool} >> "${poisonLog}"\r\nexit /b 91\r\n`);
  }
  const runtimePath = windows ? [quickBin,join(process.env.SystemRoot,'System32'),join(process.env.SystemRoot,'System32/WindowsPowerShell/v1.0'),dirname(Bun.which('git'))].join(delimiter) : quickBin;
  const env={...process.env,HOST:'127.0.0.1',PORT:String(port),CODEX_WEBUI_AUTH_MODE:'local',HOME:home,CODEX_HOME:join(home,'.codex'),CODEX_AUTH_PATH:join(home,'auth.json'),CODEX_WEBUI_CWD:project,CODEX_WEBUI_REVIEW_ROOT:project,CODEX_WEBUI_ENABLE_TERMINAL:'true',CODEX_WEBUI_ENABLE_REVIEW_WRITE:'false',SHELL:windows?join(process.env.SystemRoot,'System32/cmd.exe'):'/bin/bash',USERPROFILE:home,CODEX_WEBUI_APP_SERVER_MODE:'isolated',PATH:runtimePath};
  if (windows) {
    // Windows environment names are case insensitive; don't pass the runner's Path too.
    for (const key of Object.keys(env)) if (key !== 'PATH' && key.toUpperCase() === 'PATH') delete env[key];
    env.CODEX_WEBUI_CLOUDFLARED = connectorFixture;
  }
  delete env.CODEX_WEBUI_NODE;
  {
    // The native helper exercises its private lock in a disposable home.
    const directory = join(home,'.config','codex-remote-web','desktop');
    const input = Buffer.from(JSON.stringify({ enabled: false, options: { directory, executable: join(fixture, 'desktop.exe') } }));
    const helper = Bun.spawn([executable, 'session-configure'], { cwd: fixture, env, stdin: input, stdout: 'pipe', stderr: 'pipe' });
    const [output, errors, exit] = await Promise.all([new Response(helper.stdout).text(), new Response(helper.stderr).text(), helper.exited]);
    assert.equal(exit, 0, errors);
    const { snapshot } = JSON.parse(output); assert.equal(snapshot.previous, null); assert.equal(snapshot.current, null);
    assert.match(snapshot.generation, /^[a-f0-9-]{36}$/);
    assert.ok(existsSync(join(directory, 'session-lock.sqlite')), 'Shipped CLI must acquire its private registration lock');
  }
  // Start from a different cwd and without source: no frontend rebuild may be needed.
  server=launchGateway(executable,env);
  const serverOutput=new Response(server.stdout).text();
  const serverError=serverLog=new Response(server.stderr).text();
  for(let attempt=0;;attempt++){try {const response=await fetch(`http://127.0.0.1:${port}/api/health`);if((await response.json()).codex)break;}catch{} if(attempt>=400)throw new Error('Packaged gateway failed to start');await Bun.sleep(50);}
  for (const path of ['/', '/app.bundle.js', '/auth-bootstrap.js', '/access-session.js', '/i18n.js', '/codex-brand.js', '/workspace.css', '/remote-access.css', '/setup', '/setup.bundle.js', '/setup-assets/style.css', '/vendor/katex/katex.min.css', '/vendor/xterm/xterm.css']) assert.equal((await fetch(`http://127.0.0.1:${port}${path}`)).status,200,path);
  assert.equal(existsSync(join(unpacked,'public/app.js')),false);
  assert.equal((await (await fetch(`http://127.0.0.1:${port}/api/health`)).json()).runtime,'native-go');
  // The standalone configuration page must also start without source or an App Server.
  const setupLog=join(fixture,'setup.log');
  const setupOutput=openSync(setupLog,'w');
  try { setup=Bun.spawn([executable,'setup'],{cwd:fixture,env,stdout:setupOutput,stderr:'pipe'}); }
  finally { closeSync(setupOutput); }
  setupError=new Response(setup.stderr).text();
  let setupUrl;
  for(let attempt=0;;attempt++){try { setupUrl=readFileSync(setupLog,'utf8').match(/http:\/\/127\.0\.0\.1:\d+\/setup#setup=[A-Za-z0-9_-]+/)?.[0];if(setupUrl)break; }catch{} if(attempt>400)throw new Error('Packaged setup failed to start');await Bun.sleep(50);}
  const setupOrigin=new URL(setupUrl).origin;
  for(const path of ['/setup','/setup.bundle.js','/setup-assets/style.css','/setup-assets/workspace.css','/setup-assets/remote-access.css'])assert.equal((await fetch(setupOrigin+path)).status,200,path);
  setup.kill('SIGTERM');await setup.exited;await setupError;setup=null;

  for(const endpoint of ['/api/customize','/api/schedules','/api/library','/api/workspace/context','/api/files/search?query=visible'])assert.equal((await fetch(`http://127.0.0.1:${port}${endpoint}`)).status,200,endpoint);
  assert.equal(await (await fetch(`http://127.0.0.1:${port}/api/files/download?path=${encodeURIComponent(join(project,'visible.txt'))}`)).text(),'PACKAGED_PROJECT_FILE');
  assert.equal((await(await fetch(`http://127.0.0.1:${port}/api/library/preview?path=${encodeURIComponent(join(project,'visible.txt'))}`)).json()).text,'PACKAGED_PROJECT_FILE');
  assert.equal((await fetch(`http://127.0.0.1:${port}/api/workspace/context?cwd=${encodeURIComponent(fixture)}`)).status,400);
  const baseUrl=`http://127.0.0.1:${port}`;
  const rpc=async(method,params={})=>{const response=await fetch(baseUrl+'/api/rpc',{method:'POST',headers:{origin:baseUrl,'content-type':'application/json','x-workspace-request':'1'},body:JSON.stringify({id:1,method,params})});assert.equal(response.status,200);const data=await response.json();assert.equal(data.error,undefined,JSON.stringify(data));return data.result;};
  const documentUrl=baseUrl+'/api/files/document?cwd='+encodeURIComponent(project)+'&path=visible.txt';
  const document=await(await fetch(documentUrl)).json();assert.equal(document.text,'PACKAGED_PROJECT_FILE');
  const saved=await fetch(baseUrl+'/api/files/document',{method:'POST',headers:{origin:baseUrl,'content-type':'application/json','x-workspace-request':'1'},body:JSON.stringify({cwd:project,path:'visible.txt',revision:document.revision,text:'PACKAGED_PROJECT_EDIT'})});assert.equal(saved.status,200);assert.equal(readFileSync(join(project,'visible.txt'),'utf8'),'PACKAGED_PROJECT_EDIT');
  // Exercise real private receipt/SQLite and queue state on every native OS,
  // using a protocol fixture only. Repeating a UUID must not dispatch twice.
  const clientUserMessageId=randomUUID(), params={threadId:'thread-A',input:[{type:'text',text:'packaged fixture only'}],clientUserMessageId};
  const first=await rpc('turn/start',params),duplicate=await rpc('turn/start',params);
  assert.deepEqual(duplicate,first);assert.equal((await rpc('host/submissions/get',{id:clientUserMessageId})).status,'accepted');
  assert.ok(await rpc('host/delivery/list',{threadId:'thread-A'}));
  const ws=new WebSocket(`ws://127.0.0.1:${port}/terminal?cwd=${encodeURIComponent(project)}`);
  let terminal='';ws.on('message',data=>{terminal+=String(data);});
  await new Promise((resolve,reject)=>{ws.on('open',resolve);ws.on('error',reject);});
  const stty = process.platform === 'darwin' ? '/bin/stty' : '/usr/bin/stty';
  if (!windows) ws.send(JSON.stringify({type:'resize',cols:112,rows:37}));
  ws.send(Buffer.from(windows ? "echo PACKAGED_PTY_OK\r\nexit\r\n" : `/bin/test -t 0 && ${stty} size\nprintf 'PACKAGED_PTY_OK\\n'\nexit\n`));
  await new Promise((resolve,reject)=>{const timer=setTimeout(()=>{ws.terminate();reject(new Error('Packaged terminal timed out'));},15000);ws.on('close',()=>{clearTimeout(timer);resolve();});});
  assert.match(terminal,windows ? /(?:\r|\n)PACKAGED_PTY_OK(?:\r?\n|\x1b\[)/ : /(?:\r|\n)PACKAGED_PTY_OK\r?\n/);
  if (!windows) assert.match(terminal, /(?:\r|\n)37 112\r?\n/, 'Real PTY receives the new window size');
  let csrf,setupCookie;const base=`http://127.0.0.1:${port}`;
  const setupRequest=async(path,body)=>{
    const response=await fetch(base+'/api/setup/'+path,{method:body===undefined?'GET':'POST',headers:{origin:base,'x-setup-request':'1','content-type':'application/json',...(csrf?{'x-setup-csrf':csrf}:{}),...(setupCookie?{cookie:setupCookie}:{})},...(body===undefined?{}:{body:JSON.stringify(body)})});
    const data=await response.json();assert.ok(response.ok,JSON.stringify(data));return {response,data};
  };
  let session=await setupRequest('launch',{});session=await setupRequest('session',{key:session.data.key});csrf=session.data.csrf;setupCookie=session.response.headers.get('set-cookie').split(';')[0];
  await setupRequest('quick/start',{email:'owner@example.test'});
  for(let attempt=0;;attempt++){const {data}=await setupRequest('quick/status');if(data.phase==='ready')break;if(data.phase==='failed'||attempt>100)throw new Error(data.error||'Packaged temporary origin failed');await Bun.sleep(50);}
  const quickState=JSON.parse(readFileSync(join(fixture,'quick-state.json'),'utf8'));assert.equal(quickState.email,'owner@example.test');
  if (windows) {
    assert.match(quickState.privateHost,/^[a-f0-9]{48}\.localhost$/);
    assert.equal(JSON.stringify((await setupRequest('quick/status')).data).includes(quickState.privateHost),false);
    assert.equal((await fetch(`http://127.0.0.1:${quickState.port}/api/health`)).status,404,'Wrong Host must not expose the private origin');
    assert.equal((await fetch(`http://127.0.0.1:${quickPort}/api/health`,{redirect:'manual'})).status,302);
    assert.equal((await fetch(`http://127.0.0.1:${quickPort}/api/health`,{headers:{cookie:'fixture_quick_login=owner',origin:'https://evil.example'}})).status,403);
    assert.equal((await fetch(`http://127.0.0.1:${quickPort}/api/health`,{headers:{cookie:'fixture_quick_login=owner',origin:'https://fixture-quick.trycloudflare.com'}})).status,200);
  }
  await setupRequest('quick/stop',{});
  for(let attempt=0;;attempt++){if((await setupRequest('quick/status')).data.phase==='stopped')break;if(attempt>400)throw new Error('Packaged temporary connector did not stop');await Bun.sleep(30);}
  assert.equal(await stopGateway(server),0,await serverError);await serverOutput;assert.equal((await serverError).includes('Frontend build failed'),false);server=null;
  // The desktop path must resolve the shipped supervisor outside the source
  // tree, including with portable runtimes and the poisoned host PATH.
  // Desktop settings supply an explicit Codex executable. The first gateway
  // above separately verifies CLI discovery through the poisoned PATH.
  const desktopEnv={...env,CODEX_WEBUI_DESKTOP_CHILD:'1',CODEX_WEBUI_CODEX:join(quickBin,windows?'codex.exe':'codex')};
  for(const path of [project,desktopEnv.CODEX_WEBUI_CODEX])assert.ok(existsSync(path),`Missing desktop fixture: ${path}`);
  server=launchGateway(executable,desktopEnv);
  const desktopOutput=new Response(server.stdout).text();
  serverLog=new Response(server.stderr).text();
  for(let attempt=0;;attempt++){try{if((await(await fetch(base+'/api/health')).json()).codex)break;}catch{}if(attempt>200)throw new Error('Packaged desktop isolated supervisor failed');await Bun.sleep(50);}
  assert.deepEqual(await(await fetch(base+'/api/remote-access/status')).json(),{configured:false,management:'desktop',canManage:false});
  assert.equal((await fetch(base+'/api/setup/launch',{method:'POST',headers:{origin:base,'x-setup-request':'1','content-type':'application/json'},body:'{}'})).status,409);
  assert.equal(await stopGateway(server),0,await serverLog);await desktopOutput;assert.equal((await serverLog).includes('cannot start Codex'),false);server=null;
  assert.equal(existsSync(poisonLog),false,'Executable must not use a host runtime, installer or compiler');
  console.log('PASS: native gateway without JavaScript runtimes, workers or addons, checksum, outside-HOME and foreign-cwd gateway/setup, assets, restricted project APIs, real PTY and temporary connector');
} catch (error) {
  console.error('Packaged gateway verification failed:', error);
  throw error;
} finally {
  if(setup){setup.kill('SIGTERM');await setup.exited;console.error(await setupError);}
  if(server){await stopGateway(server);console.error(await serverLog);}
  // Use Node's Windows EPERM handling and backoff; cleanup failure still fails the test.
  if (windows) await run(['node', '-e', 'require("node:fs/promises").rm(process.argv[1], JSON.parse(process.argv[2])).catch(error => { console.error(error); process.exitCode = 1; });', fixture, JSON.stringify(fixtureRemoval)]);
  else await rm(fixture, fixtureRemoval);
}
