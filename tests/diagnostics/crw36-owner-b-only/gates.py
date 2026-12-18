"""Side-effect-free owner B-only ingress and parent diagnostic requalification."""
import datetime as dt
import re

REPO="danvilig/codex-remote-web"
RID=1442411350
OWNER="danvilig"
OID=230506945
BASE="bd0d6cf89dc01f578b50a0f3b4f1f1bfd8d28faa"
TREE="7f596996707875b7123b75b8836b613b6ae8c9cd"
REF="refs/heads/codex/crw36-owner-stock-portable-custody"
FLOW=".github/workflows/crw36-owner-b-only.yml"
JOB="installed_owner_b_only_once"
SRC_RUN=48338144738
PACK_JOB=148424796026
ARTIFACT=16302866657
ZIP=(14133871,"ae40895c4deea98413de093632a9948633c557c5fa01b7ad120620217c355f7c")
DMG=("release/codex-remote-web-0.2.1-beta.1-macos-arm64.dmg",7682775,"54fb7a25bdd63095dff57037173a7fde5c2b3f7f9bc1eb4768bb4ca4cb551001")
PORTABLE=("release/codex-remote-web-0.2.1-beta.1-macos-arm64.tar.gz",5622263,"85510b66b7757e4be80fc98e16d7420ffb5681fed2bf00bf9d7392cffcf20d45")
H40=re.compile(r"[0-9a-f]{40}\Z")
IMAGE=re.compile(r"[0-9]{8}\.[0-9]+\.[0-9]+\Z")
FRAMEWORK="/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit"
DENO={"diagnosticOnly":True,"productAcceptance":False}

class Refused(ValueError): pass

def need(condition):
    if not condition: raise Refused("controlled evidence refused")

def owner(entity):
    return isinstance(entity,dict) and entity.get("id")==OID and entity.get("login")==OWNER

def same_repo(struct):
    return struct.get("repository",{}).get("id")==RID and struct.get("head_repository",{}).get("id")==RID

def current(e,event,repo,run,job,history,parent):
    head=e.get("GITHUB_SHA","")
    need(H40.fullmatch(head) is not None and head==e.get("CRW36_STOCKPORT_APPROVED_HEAD")
         and head==e.get("GITHUB_WORKFLOW_SHA") and head!=BASE)
    need(all(e.get(k)==v for k,v in {
      "GITHUB_REPOSITORY":REPO,"GITHUB_REPOSITORY_ID":str(RID),"GITHUB_ACTOR":OWNER,"GITHUB_ACTOR_ID":str(OID),
      "GITHUB_TRIGGERING_ACTOR":OWNER,"GITHUB_REF":REF,"GITHUB_EVENT_NAME":"push","GITHUB_RUN_ATTEMPT":"1",
      "GITHUB_JOB":JOB,"GITHUB_WORKFLOW_REF":f"{REPO}/{FLOW}@{REF}","GITHUB_ACTIONS":"true",
      "RUNNER_ENVIRONMENT":"github-hosted","RUNNER_ARCH":"ARM64","RUNNER_OS":"macOS"}.items()))
    need(IMAGE.fullmatch(e.get("ImageVersion","")) is not None)
    need(repo.get("id")==RID and repo.get("full_name")==REPO and repo.get("private") is False and owner(repo.get("owner")))
    need(event.get("ref")==REF and event.get("before")=="0"*40 and event.get("after")==head
      and event.get("created") is True and event.get("deleted") is False and event.get("forced") is False
      and event.get("repository",{}).get("id")==RID and event.get("repository",{}).get("private") is False
      and owner(event.get("sender")))
    need(str(run.get("id"))==e.get("GITHUB_RUN_ID") and run.get("path")==FLOW and run.get("event")=="push"
      and run.get("head_branch")==REF.removeprefix("refs/heads/") and run.get("head_sha")==head
      and type(run.get("run_attempt")) is int and run["run_attempt"]==1 and same_repo(run)
      and owner(run.get("actor")) and owner(run.get("triggering_actor")))
    need(job.get("name")==JOB and job.get("run_id")==run["id"] and job.get("head_sha")==head and
      type(job.get("run_attempt")) is int and job["run_attempt"]==1 and job.get("labels")==["xcode-27"] and
      job.get("runner_group_name")=="GitHub Actions" and job.get("status")=="in_progress" and
      isinstance(job.get("runner_name"),str) and job["runner_name"].startswith("GitHub Actions ")
      and job["runner_name"]==e.get("RUNNER_NAME"))
    need(parent.get("sha")==head and [p.get("sha") for p in parent.get("parents",[])]==[BASE])
    # Consult durable retained control-plane history, not push.created alone.
    # A delete/create restoring the identical HEAD must not grant a second B.
    observed=history.get("workflow_runs")
    need(history.get("total_count")==1 and type(observed) is list and len(observed)==1
      and observed[0].get("id")==run["id"] and observed[0].get("head_sha")==head and observed[0].get("path")==FLOW)
    return {"image":e["ImageVersion"],"os":"27.0.1","build":"26A434","arch":"arm64"}

def owner_archive(run,pack,commit,art,now):
    need(run.get("id")==SRC_RUN and run.get("head_sha")==BASE and run.get("head_branch")=="develop"
      and run.get("run_attempt")==1 and run.get("path")==".github/workflows/platform-packages.yml"
      and run.get("event")=="push" and run.get("status")=="completed" and same_repo(run)
      and owner(run.get("actor")) and owner(run.get("triggering_actor")))
    need(pack.get("id")==PACK_JOB and pack.get("run_id")==SRC_RUN and pack.get("run_attempt")==1 and
      pack.get("name")=="package-darwin-arm64" and pack.get("labels")==["macos-15"] and pack.get("head_sha")==BASE and
      pack.get("runner_group_name")=="GitHub Actions" and pack.get("conclusion")=="success")
    need(commit.get("sha")==BASE and commit.get("tree",{}).get("sha")==TREE
      and commit.get("verification",{}).get("verified") is True and commit.get("verification",{}).get("reason")=="valid")
    src=art.get("workflow_run",{})
    need(art.get("id")==ARTIFACT and art.get("name")=="release-darwin-arm64" and
         art.get("expired") is False and art.get("size_in_bytes")==ZIP[0] and art.get("digest")=="sha256:"+ZIP[1]
         and src.get("id")==SRC_RUN and src.get("repository_id")==RID and src.get("head_repository_id")==RID and
         src.get("head_sha")==BASE and src.get("head_branch")=="develop")
    expires=dt.datetime.fromisoformat(art["expires_at"].replace("Z","+00:00"))
    need(expires>now)

def classify_public(r,guest):
    # Parent requalifies numeric claims, not the driver's original raw images.
    need(r.get("productAcceptance") is False and r.get("diagnosticOnly") is True and
         r.get("dmg")==DMG[2] and r.get("backend")=="WindowServer.ownedWindowID" and r.get("currentGuest")==guest)
    wk=r.get("loadedWebKit")
    need(isinstance(wk,dict) and wk.get("binding")=="two-current-method-IMPs-single-loaded-image"
         and wk.get("imagePath")==FRAMEWORK)
    patterns={"bundleVersion":r"[0-9]{1,6}(\.[0-9]{1,6}){1,7}","machoCurrentVersion":r"[0-9]{1,5}\.[0-9]{1,3}\.[0-9]{1,3}",
         "uuid":r"[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}"}
    need(all(isinstance(wk.get(k),str) and re.fullmatch(pattern,wk[k]) for k,pattern in patterns.items())
         and wk["uuid"]!="00000000-0000-0000-0000-000000000000" and wk["machoCurrentVersion"]!="0.0.0")
    stock=r.get("stockBaseline")
    need(type(stock) is dict and set(stock)=={"source","display","window"} and
         stock["source"]=="stock-initial-display-and-window" and
         type(stock["display"]) is int and type(stock["window"]) is int and stock["display"]==stock["window"]==0)
    rows=r.get("counts")
    need(type(rows) is list and len(rows)==3)
    counts=[]; previous=None; web=[]
    for phase,c in zip(("A0","B","A1"),rows):
        keys=("markerA","markerB","markerArea","externalWebDark","externalWebArea","externalScale",
              "internalWebDark","internalWebArea","internalScale")
        need(type(c) is dict and c.get("phase")==phase and all(type(c.get(k)) is int and c[k]>=0 for k in keys))
        a,b,m,outer,n,x,inner,j,i=(c[k] for k in keys)
        need(x in (1,2) and i in (1,2) and previous in (None,(x,i)) and
             m==48*x*x and n==37800*x*x and j==37800*i*i and a<=m and b<=m and outer<=n and 100*i*i<inner<=j)
        previous=(x,i)
        if phase=="B":need(10*min(a,b)>=9*m)
        else:need(10*max(a,b)<m)
        web.append(str(int(outer>100*x*x)))
        counts.append({"phase":phase,**{k:c[k] for k in keys}})
    computed={"000":"owned_window_external_web_missing","010":"native_marker_dependent_visibility",
              "111":"external_web_visible_in_diagnostic"}.get("".join(web),"inconclusive_variability")
    need(r.get("state")==computed)
    return {"state":computed,**DENO,"sourceRun":SRC_RUN,"sourceArtifact":ARTIFACT,"dmg":DMG[2],"currentGuest":guest,
       "loadedWebKit":{k:wk[k] for k in ("binding","imagePath","bundleVersion","machoCurrentVersion","uuid")},
       "counts":counts,"stockBaseline":{"source":"stock-initial-display-and-window","display":0,"window":0},
       "backend":"WindowServer.ownedWindowID"}
