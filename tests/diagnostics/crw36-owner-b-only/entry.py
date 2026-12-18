"""One reviewed hosted owner B job. Never publish artifact bytes or raw child output."""
from contextlib import contextmanager
import datetime as dt
from enum import Enum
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
import swift_scratch

from gates import (REPO, BASE, TREE, SRC_RUN, PACK_JOB, ARTIFACT, ZIP, DMG, PORTABLE, DENO,
                   Refused, need, current, owner_archive, classify_public)

ROOT=Path(__file__).resolve().parents[3]
API="https://api.github.com/repos/"+REPO
PORTABLE_SIDE=(PORTABLE[0]+".sha256",115,"c617b4f60c764267c885f1e5d899ba2396d3b9aec53801a02c7cf41d76facca8")
BLOBS=re.compile(r"^[a-z0-9]{3,40}\.blob\.core\.windows\.net\Z")

class NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs): return None

def output(state):
    print(json.dumps(state,sort_keys=True,separators=(",",":")),flush=True)

class StaticGate(Enum):
    CONTEXT="context"
    CURRENT_RUN="current_run"
    CURRENT_JOB="current_job"
    HISTORY="retained_history"
    EVENT="push_event"
    REPOSITORY="repository_root"
    HEAD="head_commit"
    OWNER="current_owner"
    GUEST="current_guest_checkout"
    SOURCE_RUN="source_run"
    SOURCE_JOB="source_job"
    SOURCE_COMMIT="source_commit"
    SOURCE_ARTIFACT="source_artifact"
    SOURCE_CUSTODY="source_custody"
    SCOPE="private_scope"
    DOWNLOAD="archive_download"
    UNPACK="sealed_input"
    DEPENDENCIES="dependencies"
    STOCK_SOURCE="stock_portable_source"
    STOCK_DEPS="stock_portable_dependencies"
    SWIFT_SETUP="swift_custody_setup"
    INSTALLER="installed_observation_unconfirmed"
    INSTALLER_TIMEOUT="installer_wait_timeout"
    INSTALLER_EXIT="installer_exit_unqualified"
    RECEIPT="observed_scalar_receipt_unqualified"
    RECEIPT_MISSING="installer_receipt_missing"
    RECEIPT_SHAPE="installer_receipt_shape"
    RECHECK="parent_scalar_recheck"
    TEST_SCRATCH="unexpected_test_scratch"
    SWIFT_SCRATCH="unverified_swift_scratch"
    SWIFT_DELETE="swift_scratch_delete"
    SCOPE_DELETE="private_scope_delete"
    SCOPE_READBACK="private_scope_readback"

FAILURES=(OSError,ValueError,KeyError,TypeError,AttributeError,subprocess.SubprocessError)

# Fixed reviewed labels only; never trust or surface arbitrary child detail.
STAGE_ENUMS=json.loads((ROOT/"tests/diagnostics/crw36-installed/stages.json").read_bytes())
KNOWN_STAGES=frozenset(x for group in STAGE_ENUMS.values() for x in group)

class StaticGateRefused(Refused):
    def __init__(self,stage,detail=None,prior=None):
        self.stage=stage
        self.detail=detail if isinstance(detail,str) and detail in KNOWN_STAGES else None
        self.prior=prior if isinstance(prior,str) and prior in KNOWN_STAGES and prior!='native_qualified' else None
        super().__init__("controlled static gate refused")

@contextmanager
def gate(stage):
    try:yield
    except StaticGateRefused:raise
    except FAILURES:raise StaticGateRefused(stage) from None

def fail(stage=None,detail=None,prior=None):
    result={"state":"owner_b_only_unqualified_or_unsettled",**DENO}
    if isinstance(stage,StaticGate):result["gate"]=stage.value
    if isinstance(detail,str) and detail in KNOWN_STAGES:result["detail"]=detail
    if isinstance(prior,str) and prior in KNOWN_STAGES and prior!="native_qualified":result["prior"]=prior
    output(result)

def command(*args):
    return subprocess.check_output(args,stderr=subprocess.DEVNULL,timeout=8,text=True,cwd=ROOT).strip()

class ReadOnlyGitHub:
    def __init__(self,token):
        need(bool(token))
        self.token=token
        self.op=request.build_opener(NoRedirect(),request.HTTPSHandler(context=ssl.create_default_context()))
    def named(self,path):
        # Empty is the canonical, exact repository root URL, not an
        # unvalidated override. All other requests stay under that repo.
        need(path=="" or (path.startswith("/") and not path.startswith("//")))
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
        for name,size,digest in (DMG,PORTABLE,PORTABLE_SIDE):
            matches=[x for x in z.infolist() if x.filename==name]
            need(len(matches)==1)
            item=matches[0]; filetype=stat.S_IFMT(item.external_attr>>16)
            need(not item.is_dir() and item.file_size==size and filetype in (0,stat.S_IFREG))
            dest=scope/Path(name).name
            with z.open(item) as f:copy_exact(f,dest,size,digest,30)
            out.append(dest)
        need(out[2].read_bytes()==f"{PORTABLE[2]}  {out[1].name}\n".encode("ascii"))
        return out[0],out[1]

def stage_input(e,g):
    with gate(StaticGate.CONTEXT):
        rid=e.get("GITHUB_RUN_ID","");head=e.get("GITHUB_SHA","")
        need(re.fullmatch(r"[0-9]{1,24}",rid) is not None and re.fullmatch(r"[a-f0-9]{40}",head) is not None)
    with gate(StaticGate.CURRENT_RUN):
        run=g.json(f"/actions/runs/{rid}")
        jid=run.get("workflow_id")
        need(type(jid) is int and jid>0)
    with gate(StaticGate.CURRENT_JOB):
        jobs=g.json(f"/actions/runs/{rid}/attempts/1/jobs?per_page=30")
        need(jobs.get("total_count")==1 and len(jobs.get("jobs",[]))==1)
    # A restored/deleted-and-recreated ref is rejected by retained history.
    with gate(StaticGate.HISTORY):
        history=g.json(f"/actions/workflows/{jid}/runs?head_sha={head}&per_page=20")
    with gate(StaticGate.EVENT):
        event=Path(e["GITHUB_EVENT_PATH"])
        need(0<event.stat().st_size<=262144)
        event=json.loads(event.read_bytes())
    with gate(StaticGate.REPOSITORY):repo=g.json("")
    with gate(StaticGate.HEAD):parent=g.json(f"/git/commits/{head}")
    with gate(StaticGate.OWNER):
        live=current(e,event,repo,run,jobs["jobs"][0],history,parent)
    with gate(StaticGate.GUEST):
        actual={"os":command("/usr/bin/sw_vers","-productVersion"),"build":command("/usr/bin/sw_vers","-buildVersion"),
                "arch":command("/usr/bin/uname","-m"),"image":e["ImageVersion"]}
        need(actual==live and command("git","rev-parse","HEAD")==head and command("git","rev-parse","HEAD^")==BASE)
    with gate(StaticGate.SOURCE_RUN):source=g.json(f"/actions/runs/{SRC_RUN}")
    with gate(StaticGate.SOURCE_JOB):pack=g.json(f"/actions/jobs/{PACK_JOB}")
    with gate(StaticGate.SOURCE_COMMIT):signed=g.json(f"/git/commits/{BASE}")
    with gate(StaticGate.SOURCE_ARTIFACT):artifact=g.json(f"/actions/artifacts/{ARTIFACT}")
    with gate(StaticGate.SOURCE_CUSTODY):
        owner_archive(source,pack,signed,artifact,dt.datetime.now(dt.timezone.utc))
    with gate(StaticGate.SCOPE):
        scope=Path(tempfile.mkdtemp(prefix="crw36-owner-b-only-",dir=e["RUNNER_TEMP"])).resolve()
    archive=scope/"source.zip"
    with gate(StaticGate.DOWNLOAD):g.archive(archive)
    with gate(StaticGate.UNPACK):dmg,portable=unpack(archive,scope)
    return live,scope,archive,dmg,portable

def qualify_installer_stdout(raw,live):
    if not raw.strip():raise StaticGateRefused(StaticGate.RECEIPT_MISSING)
    # One message from the exact direct installer stdout only.
    lines=raw.strip().splitlines()
    if len(lines)!=1 or len(lines[0])>3500:raise StaticGateRefused(StaticGate.RECEIPT_SHAPE)
    try:row=json.loads(lines[0])
    except ValueError:raise StaticGateRefused(StaticGate.RECEIPT_SHAPE) from None
    if type(row) is not dict or row.get("diagnosticOnly") is not True or row.get("productAcceptance") is not False:
        raise StaticGateRefused(StaticGate.RECEIPT_SHAPE)
    state=row.get("state")
    stage=row.get("diagnosticStage")
    if not isinstance(stage,str) or stage not in KNOWN_STAGES:raise StaticGateRefused(StaticGate.RECEIPT_SHAPE)
    failure={"frozen_input_or_host_refused","installed_observation_unqualified","installer_scope_quarantined_unconfirmed",
             "installer_cleanup_unconfirmed","capture_or_identity_unqualified","hosted_gate_refused"}
    measured={"owned_window_external_web_missing","native_marker_dependent_visibility",
              "external_web_visible_in_diagnostic","inconclusive_variability"}
    flags={"state","diagnosticOnly","productAcceptance","diagnosticStage"}
    prior=row.get("priorStage")
    prior_ok="priorStage" not in row or isinstance(prior,str) and prior in KNOWN_STAGES and prior!="native_qualified" and prior!=stage
    if type(state) is str and state in failure and flags<=set(row)<=flags|{"priorStage"} and stage!="native_qualified" and prior_ok:
        raise StaticGateRefused(StaticGate.RECEIPT,stage,prior)
    if type(state) is not str or state not in measured or stage!="native_qualified" or       set(row)!=flags|{"dmg","backend","currentGuest","loadedWebKit","counts","stockBaseline"}:
        raise StaticGateRefused(StaticGate.RECEIPT_SHAPE)
    with gate(StaticGate.RECHECK):result=classify_public(row,live)
    return result|{"diagnosticStage":"native_qualified"}

def prepare_stock_source(scope, checkout):
    # Source is the locally available exact parent of the admitted diagnostic
    # HEAD, already verified against the signed owner control-plane record.
    # Fetch one commit over the explicitly local-only Git protocol. Do not
    # mutate the current checkout, share its index, or configure a remote.
    checkout=checkout.resolve(strict=True)
    stock=scope/"stock-source"
    stock.mkdir(mode=0o700)
    swift_scratch.owned_dir(stock,scope.lstat().st_dev)
    env={"PATH":"/usr/bin:/bin","HOME":str(scope),"LC_ALL":"C","GIT_ALLOW_PROTOCOL":"file",
         "GIT_CONFIG_NOSYSTEM":"1","GIT_CONFIG_GLOBAL":"/dev/null",
         "GIT_TERMINAL_PROMPT":"0","GIT_NO_REPLACE_OBJECTS":"1"}
    def git(*args,cwd=stock):
        return subprocess.check_output(["/usr/bin/git","-c","core.hooksPath=/dev/null","-c","core.autocrlf=false",
            "-c","submodule.recurse=false","-c","core.fsmonitor=false",*args],cwd=cwd,env=env,stderr=subprocess.DEVNULL,timeout=15,text=True).strip()
    need(git("rev-parse","HEAD^",cwd=checkout)==BASE)
    git("init","--quiet","--template=")
    git("fetch","--quiet","--depth=1","--no-tags","--no-recurse-submodules","--",str(checkout),BASE)
    git("checkout","--quiet","--detach",BASE)
    need(git("rev-parse","HEAD","HEAD^{tree}").splitlines()==[BASE,TREE] and
         git("rev-list","--count","HEAD")=="1" and git("remote")=="" and git("status","--porcelain")=="")
    return stock

def run_installed(e,live,scope,archive,dmg,portable):
    # No API credential in the installer/children; only non-secret context.
    allowed={"PATH","HOME","USER","LOGNAME","TMPDIR","LANG","LC_ALL","CI","ImageVersion","ImageOS",
      "GITHUB_ACTIONS","GITHUB_ACTOR","GITHUB_ACTOR_ID","GITHUB_TRIGGERING_ACTOR","GITHUB_EVENT_NAME","GITHUB_JOB",
      "GITHUB_REF","GITHUB_RUN_ATTEMPT","GITHUB_RUN_ID","GITHUB_SHA","GITHUB_REPOSITORY","GITHUB_REPOSITORY_ID",
      "GITHUB_WORKFLOW_REF","GITHUB_WORKFLOW_SHA","RUNNER_ARCH","RUNNER_ENVIRONMENT","RUNNER_OS","RUNNER_TEMP","RUNNER_NAME"}
    env={k:v for k,v in e.items() if k in allowed}
    with gate(StaticGate.SCOPE):
        prep=scope/"deps-temp";prep.mkdir(mode=0o700)
        temp=scope/"test-temp";temp.mkdir(mode=0o700)
    env|={"TMPDIR":str(prep),"CODEX_WEBUI_EXPECT_MACOS_MAJOR":"27","CODEX_WEBUI_EXPECT_NATIVE_GATEWAY":"1",
      "CRW36_LOCAL_DRIVER_ENABLE":"installed-window-controlled","CRW36_INPUT_ROOT":str(scope),"CRW36_SOURCE_ARCHIVE":str(archive),
      "CODEX_WEBUI_INSTALLER":str(dmg),"CODEX_WEBUI_PORTABLE_ARCHIVE":str(portable)}
    def private(argv,log,seconds,cwd=ROOT):
        with (scope/log).open("xb") as f, (scope/(log+".stderr")).open("xb") as err:
            child=subprocess.Popen(argv,cwd=cwd,env=env,stdout=f,stderr=err,start_new_session=True)
            try:return child.wait(timeout=seconds)
            except subprocess.TimeoutExpired:
                # Neither the signal nor guest disposal proves helper exit.
                try:child.kill()
                except OSError:pass
                raise
    with gate(StaticGate.DEPENDENCIES):
        need(private(["bun","install","--frozen-lockfile"],"deps.private",240)==0)
    with gate(StaticGate.STOCK_SOURCE):stock=prepare_stock_source(scope,ROOT)
    with gate(StaticGate.STOCK_DEPS):
        need(private(["bun","install","--frozen-lockfile"],"stock-deps.private",240,cwd=stock)==0)
    env["CRW36_STOCK_PORTABLE_SOURCE"]=str(stock)
    env["TMPDIR"]=str(temp)
    # One existing installer Retina check uses bare swift -e. The already
    # hosted-proven partition leaves its CLI, actual source and output intact.
    with gate(StaticGate.SWIFT_SETUP):calls=swift_scratch.configure(scope,ROOT,env)
    with gate(StaticGate.INSTALLER):
        try:code=private(["bun","tests/browser/installer.e2e.mjs"],"b.private",290)
        except subprocess.TimeoutExpired:raise StaticGateRefused(StaticGate.INSTALLER_TIMEOUT) from None
    with gate(StaticGate.INSTALLER_EXIT):need(type(code) is int and code==1)
    with gate(StaticGate.RECEIPT_SHAPE):
        log=scope/"b.private"
        need(log.stat().st_size<=8192)
        raw=log.read_text(encoding="utf-8")
    validated=qualify_installer_stdout(raw,live)
    # Independent installer settlement precedes all of these removals.
    # Unknown compiler outputs or fixture resources remain private, no numbers.
    with gate(StaticGate.TEST_SCRATCH):
        swift_scratch.owned_dir(temp,scope.lstat().st_dev)
        need(not any(temp.iterdir()))
    with gate(StaticGate.SWIFT_SCRATCH):plan=swift_scratch.plan_cleanup(calls,scope)
    with gate(StaticGate.SWIFT_DELETE):swift_scratch.remove_known(plan)
    with gate(StaticGate.SCOPE_DELETE):
        swift_scratch.owned_dir(scope,Path(e["RUNNER_TEMP"]).resolve().lstat().st_dev)
        need(shutil.rmtree.avoids_symlink_attacks)
        shutil.rmtree(scope)
    with gate(StaticGate.SCOPE_READBACK):need(not os.path.lexists(scope))
    return validated

def main():
    os.umask(0o077)
    e=dict(os.environ)
    with gate(StaticGate.CONTEXT):g=ReadOnlyGitHub(e.get("GH_TOKEN",""))
    live,scope,archive,dmg,portable=stage_input(e,g)
    del g
    validated=run_installed(e,live,scope,archive,dmg,portable)
    output(validated)
    raise SystemExit(43) # Diagnostic-only, never a normal installer pass.

if __name__=="__main__":
    try:main()
    except StaticGateRefused as refused:
        fail(refused.stage,refused.detail,refused.prior)
        raise SystemExit(64)
    except FAILURES:
        fail()
        raise SystemExit(64)
