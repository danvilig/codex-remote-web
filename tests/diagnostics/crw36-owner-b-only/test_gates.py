import copy
import datetime as dt
from io import BytesIO
from pathlib import Path
import tempfile
import unittest

from gates import ARTIFACT, BASE, DMG, FLOW, JOB, OID, OWNER, PACK_JOB, REF, REPO, RID, SRC_RUN, TREE, ZIP
from gates import DENO, FRAMEWORK, Refused, classify_public, current, owner_archive
from entry import copy_exact

PERSON={"id":OID,"login":OWNER}
REPOSITORY={"id":RID,"full_name":REPO,"private":False,"owner":PERSON.copy()}

def case():
    h="3"*40
    image="20261216.0451.1"
    name="GitHub Actions 121"
    e={"GITHUB_SHA":h,"CRW36_WINDOWPRED_APPROVED_HEAD":h,"GITHUB_WORKFLOW_SHA":h,"GITHUB_REPOSITORY":REPO,
      "GITHUB_REPOSITORY_ID":str(RID),"GITHUB_ACTOR":OWNER,"GITHUB_ACTOR_ID":str(OID),"GITHUB_TRIGGERING_ACTOR":OWNER,
      "GITHUB_REF":REF,"GITHUB_EVENT_NAME":"push","GITHUB_RUN_ATTEMPT":"1","GITHUB_JOB":JOB,
      "GITHUB_WORKFLOW_REF":f"{REPO}/{FLOW}@{REF}","GITHUB_ACTIONS":"true","RUNNER_ENVIRONMENT":"github-hosted",
      "RUNNER_ARCH":"ARM64","RUNNER_OS":"macOS","ImageVersion":image,"GITHUB_RUN_ID":"723","RUNNER_NAME":name}
    event={"ref":REF,"before":"0"*40,"after":h,"created":True,"deleted":False,"forced":False,
           "repository":REPOSITORY.copy(),"sender":PERSON.copy()}
    run={"id":723,"path":FLOW,"run_attempt":1,"event":"push","head_sha":h,"head_branch":REF.removeprefix("refs/heads/"),
      "repository":{"id":RID},"head_repository":{"id":RID},"actor":PERSON.copy(),"triggering_actor":PERSON.copy()}
    job={"id":1975,"name":JOB,"run_id":723,"run_attempt":1,"head_sha":h,"labels":["xcode-27"],
         "status":"in_progress","runner_group_name":"GitHub Actions","runner_name":name}
    history={"total_count":1,"workflow_runs":[{"id":723,"head_sha":h,"path":FLOW}]}
    commit={"sha":h,"parents":[{"sha":BASE}]}
    return [e,event,REPOSITORY.copy(),run,job,history,commit]

def archived():
    s={"id":SRC_RUN,"head_sha":BASE,"head_branch":"develop","run_attempt":1,"path":".github/workflows/platform-packages.yml",
       "event":"push","status":"completed","repository":{"id":RID},"head_repository":{"id":RID},
       "actor":PERSON.copy(),"triggering_actor":PERSON.copy()}
    p={"id":PACK_JOB,"run_id":SRC_RUN,"run_attempt":1,"name":"package-darwin-arm64","labels":["macos-15"],
       "head_sha":BASE,"runner_group_name":"GitHub Actions","conclusion":"success"}
    c={"sha":BASE,"tree":{"sha":TREE},"verification":{"verified":True,"reason":"valid"}}
    a={"id":ARTIFACT,"name":"release-darwin-arm64","expired":False,"digest":"sha256:"+ZIP[1],"size_in_bytes":ZIP[0],
       "expires_at":"2027-03-09T15:35:02Z","workflow_run":{"id":SRC_RUN,"head_branch":"develop",
          "head_repository_id":RID,"repository_id":RID,"head_sha":BASE}}
    t=dt.datetime(2026,12,18,tzinfo=dt.timezone.utc)
    return [s,p,c,a,t]

class Gates(unittest.TestCase):
    def test_exact(self):
        self.assertEqual(current(*case())["build"],"26A434")
        owner_archive(*archived())
    def test_untrusted_actor_repo_and_runner(self):
        for index,key,value in [(0,"GITHUB_ACTOR_ID","123"),(0,"CRW36_WINDOWPRED_APPROVED_HEAD",""),
          (1,"sender",{"id":OID,"login":"untrusted"}),(1,"ref","refs/heads/develop"),(1,"created",False),
          (1,"before","3"*40),(3,"triggering_actor",{"id":OID+1,"login":OWNER}),
          (3,"head_repository",{"id":1495785860}),(4,"labels",["xcode-27-xlarge"])]:
            with self.subTest(key=key):
                c=case();c[index][key]=value
                with self.assertRaises(Refused):current(*c)
    def test_same_hash_restore_with_fresh_creation_is_not_new_B(self):
        c=case()
        c[5]["workflow_runs"].append({"id":700,"head_sha":c[0]["GITHUB_SHA"],"path":FLOW})
        c[5]["total_count"]=2
        with self.assertRaises(Refused):current(*c)
        for n in (None,0):
            c=case();c[5]={"total_count":n,"workflow_runs":[]}
            with self.assertRaises(Refused):current(*c)
    def test_expiry_swapped_owner_archive_and_unsigned_source_rejected(self):
        for index,key,value in [(3,"expired",True),(3,"digest","sha256:"+"a"*64),(3,"id",17185757255),
             (1,"conclusion","failure"),(2,"verification",{"verified":False}),
             (0,"head_repository",{"id":1495785860})]:
            with self.subTest(key=key):
                c=archived();c[index][key]=value
                with self.assertRaises(Refused):owner_archive(*c)
        z=archived();z[4]=dt.datetime(2028,1,1,tzinfo=dt.timezone.utc)
        with self.assertRaises(Refused):owner_archive(*z)
    def test_independent_labels_dont_promote_wrong_b_or_a(self):
        guest=current(*case())
        wk={"binding":"two-current-method-IMPs-single-loaded-image","imagePath":FRAMEWORK,
              "bundleVersion":"22625.1.29.11.28","machoCurrentVersion":"625.1.29","uuid":"78738128-1ef2-46cf-9a9c-d43814bac31b"}
        r={"state":"owned_window_external_web_missing",**DENO,"dmg":DMG[2],"backend":"WindowServer.ownedWindowID",
          "currentGuest":guest,"loadedWebKit":wk,"stockBaseline":{"source":"stock-initial-display-and-window","display":0,"window":0},
          "counts":[
            {"phase":p,"markerA":48 if p=="B" else 0,"markerB":48 if p=="B" else 0,"markerArea":48,
             "externalWebDark":0,"externalWebArea":37800,"externalScale":1,
             "internalWebDark":1344,"internalWebArea":37800,"internalScale":1} for p in ("A0","B","A1")]}
        self.assertEqual(classify_public(r,guest)["state"],r["state"])
        for arm,k,v in [(1,"markerB",0),(0,"markerB",48),(2,"markerArea",0),(1,"externalWebDark",101),(1,"internalWebDark",0),
            (0,"externalScale",2),(2,"externalWebArea",1)]:
            x=copy.deepcopy(r);x["counts"][arm][k]=v
            with self.subTest(k=k),self.assertRaises(Refused):classify_public(x,guest)
        with self.assertRaises(Refused):classify_public({**r,"loadedWebKit":{}},guest)
        for stock in (None,{"source":"stock-initial-display-and-window","display":False,"window":0},
                      {"source":"stock-initial-display-and-window","display":0,"window":1},
                      {"source":"stock-initial-display-and-window","display":0,"window":0,"path":"raw"}):
            with self.subTest(stock=stock),self.assertRaises(Refused):classify_public({**r,"stockBaseline":stock},guest)
    def test_archive_stream_never_overwrites_and_rejects_substitution(self):
        sha="ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb"
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/"sealed"
            copy_exact(BytesIO(b"a"),p,1,sha,1)
            self.assertEqual(p.read_bytes(),b"a")
            with self.assertRaises(FileExistsError):copy_exact(BytesIO(b"b"),p,1,sha,1)
            with self.assertRaises(Refused):copy_exact(BytesIO(b"b"),Path(d)/"swap",1,sha,1)
            with self.assertRaises(Refused):copy_exact(BytesIO(b"aa"),Path(d)/"trailer",1,sha,1)

if __name__=="__main__":unittest.main()
