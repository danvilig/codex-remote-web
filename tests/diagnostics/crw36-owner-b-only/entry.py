"""One reviewed hosted owner B job. Never publish artifact bytes or raw child output."""
import datetime as dt
import hashlib
import shutil
import json
import os
from pathlib import Path
import re
import ssl
import stat
import subprocess
import tempfile
import time
from urllib import request, error, parse
import zipfile

from gates import (REPO, BASE, SRC_RUN, PACK_JOB, ARTIFACT, ZIP, DMG, PORTABLE, DENO,
                   Refused, need, current, owner_archive, classify_public)

ROOT=Path(__file__).resolve().parents[3]
API="https://api.github.com/repos/"+REPO
BLOBS=re.compile(r"^[a-z0-9]{3,40}\.blob\.core\.windows\.net\Z")

class NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs): return None

def output(state):
    print(json.dumps(state,sort_keys=True,separators=(",",":")),flush=True)

def fail():
    output({"state":"owner_b_only_unqualified_or_unsettled",**DENO})

def command(*args):
    return subprocess.check_output(args,stderr=subprocess.DEVNULL,timeout=8,text=True,cwd=ROOT).strip()

class ReadOnlyGitHub:
    def __init__(self,token):
        need(bool(token))
        self.token=token
        self.op=request.build_opener(NoRedirect(),request.HTTPSHandler(context=ssl.create_default_context()))
    def named(self,path):
        need(path.startswith("/") and not path.startswith("//"))
        return request.Request(API+path,headers={"Accept":"application/vnd.github+json",
            "Authorization":"Bearer "+self.token,"X-GitHub-Api-Version":"2022-11-28","User-Agent":"CRW36-owner-b-only"})
    def json(self,path):
        with self.op.open(self.named(path),timeout=8) as r:
            body=r.read(512001)
        need(len(body)<=512000)
        return json.loads(body)
    def archive(self,destination):
        # GitHub's official endpoint uses one expiring 302. Never print the
        # URL or forward GH_TOKEN/SAS request credentials to a third host.
        try:
            with self.op.open(self.named(f"/actions/artifacts/{ARTIFACT}/zip"),timeout=12):
                raise Refused("expected canonical signed archive redirect")
        except error.HTTPError as e:
            need(e.code==302)
            location=e.headers.get("Location","")
            e.close()
        u=parse.urlsplit(location)
        need(u.scheme=="https" and u.hostname is not None and BLOBS.fullmatch(u.hostname) is not None and
             u.username is None and u.password is None and u.port in (None,443) and
             u.path.startswith("/actions-results/") and bool(u.query) and not u.fragment)
        rq=request.Request(location,headers={"User-Agent":"CRW36-owner-b-only","Accept":"application/octet-stream"})
        need(not rq.has_header("Authorization"))
        with self.op.open(rq,timeout=12) as r:
            need(r.status==200)
            copy_exact(r,destination,*ZIP,timeout=45)

def copy_exact(stream,destination,size,digest,timeout):
    until=time.monotonic()+timeout
    h=hashlib.sha256();seen=0
    fd=os.open(destination,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o400)
    with os.fdopen(fd,"wb") as f:
        while True:
            need(time.monotonic()<until)
            part=stream.read(min(262144,size+1-seen))
            if not part:break
            seen+=len(part)
            need(seen<=size)
            h.update(part);f.write(part)
        f.flush();os.fsync(f.fileno())
    need(seen==size and h.hexdigest()==digest)

def unpack(archive,scope):
    # Only fixed known names. No archive extraction of directories/links.
    with zipfile.ZipFile(archive) as z:
        out=[]
        for name,size,digest in (DMG,PORTABLE):
            matches=[x for x in z.infolist() if x.filename==name]
            need(len(matches)==1)
            item=matches[0]; filetype=stat.S_IFMT(item.external_attr>>16)
            need(not item.is_dir() and item.file_size==size and filetype in (0,stat.S_IFREG))
            dest=scope/Path(name).name
            with z.open(item) as f:copy_exact(f,dest,size,digest,30)
            out.append(dest)
        return out[0],out[1]

def main():
    os.umask(0o077)
    e=dict(os.environ)
    rid=e.get("GITHUB_RUN_ID","");head=e.get("GITHUB_SHA","")
    need(re.fullmatch(r"[0-9]{1,24}",rid) is not None and re.fullmatch(r"[a-f0-9]{40}",head) is not None)
    g=ReadOnlyGitHub(e.get("GH_TOKEN",""))
    run=g.json(f"/actions/runs/{rid}")
    jid=run.get("workflow_id")
    need(type(jid) is int and jid>0)
    jobs=g.json(f"/actions/runs/{rid}/attempts/1/jobs?per_page=30")
    need(jobs.get("total_count")==1 and len(jobs.get("jobs",[]))==1)
    # Check all retained runs of this exact workflow/head, not only successes
    # or this branch. A normal restored/deleted-and-recreated ref is rejected.
    history=g.json(f"/actions/workflows/{jid}/runs?head_sha={head}&per_page=20")
    event=Path(e["GITHUB_EVENT_PATH"])
    need(0<event.stat().st_size<=262144)
    live=current(e,json.loads(event.read_bytes()),g.json(""),run,jobs["jobs"][0],history,g.json(f"/git/commits/{head}"))
    actual={"os":command("/usr/bin/sw_vers","-productVersion"),"build":command("/usr/bin/sw_vers","-buildVersion"),
            "arch":command("/usr/bin/uname","-m"),"image":e["ImageVersion"]}
    need(actual==live and command("git","rev-parse","HEAD")==head and command("git","rev-parse","HEAD^")==BASE)
    owner_archive(g.json(f"/actions/runs/{SRC_RUN}"),g.json(f"/actions/jobs/{PACK_JOB}"),
        g.json(f"/git/commits/{BASE}"),g.json(f"/actions/artifacts/{ARTIFACT}"),dt.datetime.now(dt.timezone.utc))
    scope=Path(tempfile.mkdtemp(prefix="crw36-owner-b-only-",dir=e["RUNNER_TEMP"])).resolve()
    archive=scope/"source.zip";g.archive(archive)
    dmg,portable=unpack(archive,scope)
    del g
    # No API credential in the installer/children; only non-secret context.
    allowed={"PATH","HOME","USER","LOGNAME","TMPDIR","LANG","LC_ALL","CI","ImageVersion","ImageOS",
      "GITHUB_ACTIONS","GITHUB_ACTOR","GITHUB_ACTOR_ID","GITHUB_TRIGGERING_ACTOR","GITHUB_EVENT_NAME","GITHUB_JOB",
      "GITHUB_REF","GITHUB_RUN_ATTEMPT","GITHUB_RUN_ID","GITHUB_SHA","GITHUB_REPOSITORY","GITHUB_REPOSITORY_ID",
      "GITHUB_WORKFLOW_REF","GITHUB_WORKFLOW_SHA","RUNNER_ARCH","RUNNER_ENVIRONMENT","RUNNER_OS","RUNNER_TEMP","RUNNER_NAME"}
    env={k:v for k,v in e.items() if k in allowed}
    temp=scope/"temp";temp.mkdir(mode=0o700)
    env|={"TMPDIR":str(temp),"CODEX_WEBUI_EXPECT_MACOS_MAJOR":"27","CODEX_WEBUI_EXPECT_NATIVE_GATEWAY":"1",
      "CRW36_LOCAL_DRIVER_ENABLE":"installed-window-controlled","CRW36_INPUT_ROOT":str(scope),"CRW36_SOURCE_ARCHIVE":str(archive),
      "CODEX_WEBUI_INSTALLER":str(dmg),"CODEX_WEBUI_PORTABLE_ARCHIVE":str(portable)}
    def private(argv,log,seconds):
        with (scope/log).open("xb") as f:
            child=subprocess.Popen(argv,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,start_new_session=True)
            try:return child.wait(timeout=seconds)
            except subprocess.TimeoutExpired:
                # Neither the signal nor guest disposal proves helper exit.
                child.kill()
                raise Refused("owned job cleanup unconfirmed")
    need(private(["bun","install","--frozen-lockfile"],"deps.private",240)==0)
    code=private(["bun","tests/browser/installer.e2e.mjs"],"b.private",290)
    need(type(code) is int and code==1)
    log=scope/"b.private"
    need(log.stat().st_size<384000)
    allowed_states={"owned_window_external_web_missing","native_marker_dependent_visibility",
      "external_web_visible_in_diagnostic","inconclusive_variability"}
    observed=[]
    for line in log.read_text(errors="replace").splitlines():
        if not line.startswith("{") or len(line)>3500:continue
        try:row=json.loads(line)
        except ValueError:continue
        if row.get("state") in allowed_states:observed.append(row)
    need(len(observed)==1 and not any(temp.iterdir()))
    validated=classify_public(observed[0],live)
    # With the installer proof valid, only private inputs/logs remain. No upload.
    shutil.rmtree(scope)
    need(not scope.exists())
    output(validated)
    raise SystemExit(43) # Diagnostic-only, never a normal installer pass.

if __name__=="__main__":
    try:main()
    except (OSError,ValueError,KeyError,TypeError,AttributeError,subprocess.SubprocessError):
        fail()
        raise SystemExit(64)
