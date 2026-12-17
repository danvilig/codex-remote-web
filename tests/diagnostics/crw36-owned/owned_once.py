"""Private, non-interactive readout for CRW's frozen owned-window v5 fixture."""
import hashlib, json, math, os, pathlib, re, selectors, shutil, subprocess as sp, sys, tempfile, time
from contextlib import suppress
P = pathlib.Path
ROOT = P(__file__).resolve().parent
BASE = 'afbcbc7cf1edc7c091a73715b45349681216f7da'
BRANCH = 'refs/heads/codex/macos27-owned-liveframe-26a434'
REPO = 'danvilig/codex-remote-web'
YAML = '.github/workflows/crw36-owned-liveframe.yml'
PKG = 'tests/diagnostics/crw36-owned/'
MANIFEST = '2aa0254b6bd4eb1eabd8816deef82a7de5c8e3e1d20dae291228713055be6dc4'
OS, WK = '26A434', '22625.1.29.11.28'
VERDICTS = ['inconclusive','sharedExternalLossWithFreshFrames','streamRecoversForeground','streamStateAssociatedWithBothReaders']
LABELS = ['A0'] + ['B%d-%s' % (i, s) for i in range(3) for s in ['stream-before','one-shot','stream-after']] + ['A1']
GITKEYS = ['CI','GITHUB_ACTIONS','RUNNER_ENVIRONMENT','RUNNER_OS','RUNNER_ARCH','GITHUB_REPOSITORY','GITHUB_EVENT_NAME','GITHUB_REF','GITHUB_WORKFLOW_REF','GITHUB_SHA','GITHUB_WORKFLOW_SHA','GITHUB_JOB','GITHUB_RUN_ATTEMPT','GITHUB_RUN_ID']
def require(ok):
    if not ok: raise ValueError('invalid evidence')
def sha(data): return hashlib.sha256(data).hexdigest()
def sources():
    data = (ROOT/'review.sha256').read_bytes()
    require(sha(data)==MANIFEST)
    result=[]
    for row in data.decode('ascii').splitlines():
        digest,name=row.split('  ')
        f=ROOT/name
        require(not f.is_symlink() and f.is_file() and sha(f.read_bytes())==digest)
        result.append(name)
    return result
def uint(a,maxv=2**64-1):
    require(type(a) is int and 0<=a<=maxv)
    return a
def unique(pairs):
    obj={}
    for k,v in pairs:
        require(k not in obj)
        obj[k]=v
    return obj

def strictly(*xs):
    require(all(x<y for x,y in zip(xs,xs[1:])))

def area(box,dx,dy,scale):
    # Same evaluation order as the v5 CGRect and RasterScope.bounds. A
    # legitimate fractional offset may shrink a denominator by a pixel.
    x,y,w,h=box
    x+=dx; y+=dy
    return (math.floor((x+w)*scale)-math.ceil(x*scale))*(math.floor((y+h)*scale)-math.ceil(y*scale))

_ROIS=[
 ('native phase',(218,68,12,16),5,.90),
 ('native nonce',(242,68,12,16),2,.90),
 ('AppKit opaque',(46,62,100,35),1,.90),
 ('AppKit text',(36,12,208,26),1,.025),
 ('Metal opaque',(366,55,135,36),1,.90),
 ('WebKit background',(500,260,50,35),1,.90),
 ('WebKit magenta',(54,182,70,38),1,.90),
 ('WebKit green',(190,182,70,38),1,.90),
 ('WebKit text',(44,258,310,47),1,.025),
]
def marker(s,dx,dy,scale):
    def count(box): return area(box,dx,dy,scale)
    require(type(s['rois']) is list and len(s['rois'])==len(_ROIS))
    hits=[]
    for o,(name,box,n,frac) in zip(s['rois'],_ROIS):
        total=count(box); minimum=math.ceil(total*frac)
        require(o['name']==name and uint(o['total'])==total and uint(o['minimum'])==minimum)
        m=o['matches']; require(type(m) is list and len(m)==n)
        accepted=[i for i,x in enumerate(m) if uint(x,total)>=minimum]
        hits.append(accepted[0] if len(accepted)==1 else None)
    require(hits[:2]==[s['epoch']+1,s['nonce']])
    native=all(k==0 for k in hits[2:5]); backdrop=hits[5]==0
    require(s['positiveNative'] is native and s['positiveBackdrop'] is backdrop)
    p=s['foregroundProof']
    guarded=count((22,152,596,176)); text=count((44,257,310,49))
    solids=[count((46,174,101,58)),count((182,174,101,58))]
    require(uint(p['guardedPixels'])==guarded and uint(p['textArea'])==text)
    require(type(p['solidTotals']) is list and [uint(x) for x in p['solidTotals']]==solids)
    xs=p['solidMatches']; require(type(xs) is list and len(xs)==2)
    matches=[uint(x,y) for x,y in zip(xs,solids)]
    bg=uint(p['exactBackground'],guarded); alpha=uint(p['notOpaque'],guarded-bg)
    other=guarded-bg-alpha
    out=uint(p['outsideArtworkNonBackground'],other)
    ink=uint(p['textNonBackground'],min(text,other))
    white=uint(p['textWhite'],ink); chromatic=uint(p['textUnexpected'],ink-white)
    # Solids, text and outside-artwork are disjoint in the guarded viewport;
    # use both lower and upper bounds on the opaque nonbackground count.
    envelopes=[count((44,172,105,62)),count((180,172,105,62))]
    kind=p['reason']
    if kind=='referenceNotUniform':
        # Sentinel counters reflect no artwork scan in v5, not nonbackground.
        require(not any([bg,alpha,out,*matches,white,ink,chromatic]))
    else:
        require(sum(matches)+ink+out<=other<=sum(envelopes)+ink+out)
        if bg==guarded and alpha==0: expected='provenBackgroundReplacement'
        elif alpha==out==chromatic==0 and matches==solids and 25*text<=1000*white and 100*white<=35*text and 100*ink<=45*text:
            expected='matchingArtwork'
        else: expected='incompleteOrUnexpectedArtwork'
        require(kind==expected)
    state={'provenBackgroundReplacement':'absent','matchingArtwork':'shown'}.get(kind,'ambiguous') if native and backdrop else 'ambiguous'
    require(s['foreground']==state)
    return dict(marker=state,native=native,backdrop=backdrop,reason=kind,guarded=guarded,
                background=bg,nonopaque=alpha,outside=out,solidMatches=matches,solidTotals=solids,
                textWhite=white,textInk=ink,textUnexpected=chromatic,textArea=text)

def scalar(buf,pid,rc):
    require(rc in (0,70) and len(buf)<=65536)
    r=json.loads(buf,object_pairs_hook=unique); v=r['verdict']; samples=r['samples']
    require(v in VERDICTS and r['systemBuild']==OS and r['kitBuild']==WK and uint(r['ownPID'])==pid)
    require(uint(r['ownWindowID'],2**32-1)>0 and (uint(r['width']),uint(r['height'])) in [(640,392),(1280,784)])
    require(type(r['internalPaint']) is bool and type(samples) is list and 1<=len(samples)<=11)
    counts=[uint(r[k],144) for k in ('callbacks','complete','challenged')]
    require(counts[2]<=counts[1]<=counts[0] and counts[-1]<=6)
    dx,dy=r['layoutDX'],r['layoutDY']
    require(type(dx) in (int,float) and -1<=dx<=1 and type(dy) in (int,float) and 0<=dy<=48)
    s0,final,r0,r1=[uint(r[k]) for k in ('processStart','reportTick','a0Ready','a1Ready')]
    attempt,start,stop,drained=[uint(r[k]) for k in ('streamAttempt','streamStart','streamStop','streamDrained')]
    numer,denom=(uint(r[k],2**32-1) for k in ('timeNumer','timeDenom'))
    require(numer>0 and denom>0)
    strictly(0,s0,r0,final)
    require((final-s0)*numer<30_000_000_000*denom)
    if len(samples)==1:
        require(attempt==start==stop==drained==r1==0 and counts==[0,0,0] and not r['internalPaint'])
    else:
        strictly(r0,attempt,start,stop,drained,final)
        require((drained-attempt)*numer<12_000_000_000*denom)
        if len(samples)==11: strictly(drained,r1,final)
        else: require(r1==0 and not r['internalPaint'])
    selected=[]; prior=r0; stream_reads=0
    for i,s in enumerate(samples):
        label=s['label']; require(label==LABELS[i])
        reader_one_shot=i in (0,2,5,8,10)
        if not reader_one_shot: stream_reads+=1
        if i==1: prior=start
        if i==10: prior=r1
        issued,t,c,checked=[uint(s[k]) for k in ('issuedTick','readTick','callbackTick','checkedTick')]
        require(t<=c and (not reader_one_shot or t==c))
        strictly(prior,issued,t,checked,final)
        require(c<checked)
        if i==0 and attempt: require(checked<attempt)
        if 1<=i<=9: require(checked<stop)
        require(type(s['epoch']) is int and type(s['nonce']) is int)
        require(s['epoch']==(-1 if i==0 else 3 if i==10 else (i-1)//3))
        require(s['nonce']==(1 if i in (3,6,9) else 0))
        # Any B sample following the one-shot must have a later pulse issue,
        # display, callback AND completion; matching epochs alone are not enough.
        selected.append(dict(label=label,issuedTick=issued,readTick=t,callbackTick=c,checkedTick=checked,
                             **marker(s,dx,dy,r['width']//640)))
        prior=checked
    require(stream_reads==counts[-1])
    marks=[x['marker'] for x in selected]
    i0,i1=[uint(r[k]) for k in ('internalStart','internalChecked')]
    if len(marks)==1: require(marks[0]!='absent')
    else: require(marks[0]=='absent')
    if len(marks)==11 and 'ambiguous' not in marks:
        strictly(prior,i0,i1,final)
    else:
        if len(marks)>1: require(marks.index('ambiguous')==len(marks)-1)
        require(i0==i1==0 and not r['internalPaint'])
    if rc==0:
        require(v!='inconclusive' and len(samples)==11 and r['internalPaint'] and counts[-1]==6)
        pattern={'streamRecoversForeground':['shown','absent','shown'],
                 'sharedExternalLossWithFreshFrames':['absent']*3,
                 'streamStateAssociatedWithBothReaders':['shown']*3}[v]
        require(marks==['absent']+pattern*3+['absent'])
    else: require(v=='inconclusive')
    return dict(verdict=v,osBuild=OS,wkBuild=WK,pid=pid,windowID=r['ownWindowID'],width=r['width'],height=r['height'],
                counts=counts,streamAttempt=attempt,streamStart=start,streamStop=stop,streamDrained=drained,
                processStart=s0,reportTick=final,timeNumer=numer,timeDenom=denom,a0Ready=r0,a1Ready=r1,
                internalPaint=r['internalPaint'],internalStart=i0,internalChecked=i1,samples=selected)
def run_quiet(cmd,expect=0,env=None):
    require(sp.run(cmd,stdin=sp.DEVNULL,stdout=sp.DEVNULL,stderr=sp.DEVNULL,timeout=150,env=env).returncode==expect)
def build(td,files):
    app=td/'Owned.app'; contents=app/'Contents'; out=contents/'MacOS'/'owned-harness'
    out.parent.mkdir(parents=True); shutil.copyfile(ROOT/'Info-review.plist',contents/'Info.plist')
    compile_env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','HOME':str(td),'TMPDIR':str(td)}
    run_quiet(['/usr/bin/xcrun','swiftc','-parse-as-library','-O','-warnings-as-errors','-swift-version','5',
               '-target','arm64-apple-macosx15.0','-module-cache-path',str(td/'modules')]+
              [str(ROOT/f) for f in files if f.endswith('.swift')]+['-o',out],env=compile_env)
    run_quiet(['/usr/bin/codesign','--force','--sign','-','--timestamp=none',app],env=compile_env)
    run_quiet(['/usr/bin/codesign','--verify','--strict',app],env=compile_env)
    return out
def read_bounded(out,env):
    # Exactly the directly spawned child, no system-wide process or window queries.
    end=time.monotonic()+36
    with sp.Popen([out,'--hosted-own-window-once'],env=env,stdin=sp.DEVNULL,stdout=sp.PIPE,stderr=sp.DEVNULL) as child:
        try:
            data=bytearray()
            with selectors.DefaultSelector() as sel:
                sel.register(child.stdout,selectors.EVENT_READ)
                while True:
                    require(time.monotonic()<end and sel.select(max(0,end-time.monotonic())))
                    v=os.read(child.stdout.fileno(),min(4096,65537-len(data)))
                    if not v: break
                    data.extend(v); require(len(data)<=65536)
            rc=child.wait(timeout=max(0,end-time.monotonic()))
            if not data: return rc,None
            return rc,scalar(data,child.pid,rc)
        finally:
            if child.poll() is None:
                with suppress(ProcessLookupError): child.kill()
                child.wait(timeout=3)
def git(*args):
    return sp.check_output(['/usr/bin/git','-C',str(ROOT),*args],stderr=sp.DEVNULL,timeout=12).decode('ascii').strip()
def admission(files):
    e=os.environ
    expected={'CI':'true','GITHUB_ACTIONS':'true','RUNNER_ENVIRONMENT':'github-hosted','RUNNER_OS':'macOS','RUNNER_ARCH':'ARM64',
              'GITHUB_REPOSITORY':REPO,'GITHUB_EVENT_NAME':'push','GITHUB_REF':BRANCH,'GITHUB_WORKFLOW_REF':REPO+'/'+YAML+'@'+BRANCH,
              'GITHUB_JOB':'owned_window_once','GITHUB_RUN_ATTEMPT':'1'}
    require(all(e.get(k)==v for k,v in expected.items()))
    head=e.get('GITHUB_SHA','')
    require(re.fullmatch(r'[0-9a-f]{40}',head) and re.fullmatch(r'[0-9]{1,24}',e.get('GITHUB_RUN_ID','')))
    require(e.get('GITHUB_WORKFLOW_SHA')==head and git('rev-list','--parents','-n','1','HEAD')==head+' '+BASE)
    allowed={YAML}|{PKG+n for n in ['owned_once.py','review.sha256']+files}
    require(git('status','--porcelain=v1','--untracked-files=no')=='')
    diff=git('diff','--no-relative','--name-status','--no-renames',BASE,head).splitlines()
    require({row.split('\t')[1] for row in diff if row.startswith('A\t')}==allowed and len(diff)==len(allowed))
    require(os.geteuid()>0 and os.stat('/dev/console').st_uid==os.geteuid() and
            sp.check_output(['/usr/bin/sw_vers','-buildVersion']).decode().strip()==OS)
    return {k:e[k] for k in GITKEYS}
def main(argv):
    require(argv in (['--offline-build'],['--hosted-once']))
    files=sources()
    if argv==['--offline-build']:
        with tempfile.TemporaryDirectory() as scratch:
            out=build(P(scratch),files)
            for args,rc in [([],64),(['--offline-self-test'],0),(['--offline-test-watchdog-expiry'],75),
                            (['--offline-test-watchdog-cancel'],0)]: run_quiet([out]+args,rc)
        print('Offline: verified frozen sources; signed bundle, refusal, harness and deadline controls passed.'); return 0
    e=admission(files)
    td=P(os.environ['RUNNER_TEMP']).resolve(strict=True)
    require(td.is_dir() and td.stat().st_uid==os.geteuid())
    with tempfile.TemporaryDirectory(dir=td) as s:
        out=build(P(s),files)
        # Existing GUI login and TCC are checked again by exact signed child before opening its own window.
        e.update({k:os.environ[k] for k in ('HOME','TMPDIR','USER','LOGNAME','PATH') if k in os.environ})
        rc,receipt=read_bounded(out,e)
    print(json.dumps({'diagnosticOnly':True,'commit':e['GITHUB_SHA'],'run':e['GITHUB_RUN_ID'],
                      'exit':rc,'evidence':receipt},separators=(',',':')))
    return 0 if rc==0 and receipt is not None else 70
if __name__=='__main__':
    try: sys.exit(main(sys.argv[1:]))
    except Exception:
        print('INCONCLUSIVE: admission, build or bounded scalar receipt failed; no fallback.',file=sys.stderr);sys.exit(70)
