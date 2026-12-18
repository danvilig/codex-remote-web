"""Replay exact entry URL/redirect/staging code. No real network or child process."""
from contextlib import redirect_stdout
from hashlib import sha256
from io import BytesIO, StringIO
from email.message import Message
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib import request, response
import zipfile

import entry
from gates import ARTIFACT, BASE, DMG, PORTABLE, PACK_JOB, SRC_RUN
from test_gates import case, archived

class FakeHTTPS(request.HTTPSHandler):
    def __init__(self,routes):
        super().__init__()
        self.routes=routes
        self.observed=[]

    def https_open(self,req):
        self.observed.append((req.get_method(),req.full_url,req.get_header("Authorization")))
        status,headers,body=self.routes[req.full_url]
        msg=Message()
        for k,v in headers.items():msg[k]=v
        result=response.addinfourl(BytesIO(body),msg,req.full_url,status)
        result.msg={200:"OK",302:"Found",403:"Forbidden"}[status]
        return result

class Ingress(unittest.TestCase):
    def setUp(self):
        d=tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.temp=Path(d.name)
        e,event,repo,run,job,history,head=case()
        source,pkg,commit,artifact,_=archived()
        self.e=e|{"GITHUB_EVENT_PATH":str(self.temp/"event.json"),"RUNNER_TEMP":str(self.temp)}
        (self.temp/"event.json").write_text(json.dumps(event))
        run["workflow_id"]=199
        self.head=e["GITHUB_SHA"]
        self.dmgb=b"inert DMG bytes never mounted"
        self.portb=b"inert portable bytes never executed"
        self.sideb=f"{sha256(self.portb).hexdigest()}  {Path(PORTABLE[0]).name}\n".encode("ascii")
        buf=BytesIO()
        with zipfile.ZipFile(buf,"w") as z:
            z.writestr(DMG[0],self.dmgb)
            z.writestr(PORTABLE[0],self.portb)
            z.writestr(PORTABLE[0]+".sha256",self.sideb)
        self.zipbytes=buf.getvalue()
        def facts(b):return (len(b),sha256(b).hexdigest())
        zfacts=facts(self.zipbytes)
        artifact|={"size_in_bytes":zfacts[0],"digest":"sha256:"+zfacts[1],"expires_at":"2099-01-01T00:00:00Z"}
        self.routes={}
        def route(path,value):
            self.routes[entry.API+path]=(200,{"Content-Type":"application/json"},json.dumps(value).encode())
        route("/actions/runs/723",run)
        route("/actions/runs/723/attempts/1/jobs?per_page=30",{"total_count":1,"jobs":[job]})
        route(f"/actions/workflows/199/runs?head_sha={self.head}&per_page=20",history)
        route("",repo)
        route(f"/git/commits/{self.head}",head)
        route(f"/actions/runs/{SRC_RUN}",source)
        route(f"/actions/jobs/{PACK_JOB}",pkg)
        route(f"/git/commits/{BASE}",commit)
        route(f"/actions/artifacts/{ARTIFACT}",artifact)
        self.zipurl=entry.API+f"/actions/artifacts/{ARTIFACT}/zip"
        self.blob="https://syntheticresults.blob.core.windows.net/actions-results/archive?sig=offline"
        self.routes[self.zipurl]=(302,{"Location":self.blob},b"")
        self.routes[self.blob]=(200,{"Content-Type":"application/octet-stream"},self.zipbytes)
        self.fake=FakeHTTPS(self.routes)
        self.client=entry.ReadOnlyGitHub("inert")
        self.client.op=request.build_opener(entry.NoRedirect(),self.fake)
        self.addCleanup(patch.stopall)
        patch.multiple(entry,ZIP=zfacts,DMG=(DMG[0],*facts(self.dmgb)),PORTABLE=(PORTABLE[0],*facts(self.portb)),
                       PORTABLE_SIDE=(PORTABLE[0]+".sha256",*facts(self.sideb))).start()
        patch("gates.ZIP",zfacts).start()
        commands={("/usr/bin/sw_vers","-productVersion"):"27.0.1",("/usr/bin/sw_vers","-buildVersion"):"26A434",
          ("/usr/bin/uname","-m"):"arm64",("git","rev-parse","HEAD"):self.head,("git","rev-parse","HEAD^"):BASE}
        patch("entry.command",side_effect=lambda *args:commands[args]).start()

    def test_exact_current_and_historical_API_to_sealed_inputs(self):
        live,scope,archive,dmg,portable=entry.stage_input(self.e,self.client)
        self.assertEqual(live,{"os":"27.0.1","build":"26A434","arch":"arm64","image":"20261216.0451.1"})
        self.assertEqual(scope.parent,self.temp.resolve())
        self.assertEqual(scope.stat().st_mode&0o777,0o700)
        for p,b in ((archive,self.zipbytes),(dmg,self.dmgb),(portable,self.portb),(Path(str(portable)+".sha256"),self.sideb)):
            self.assertEqual(p.parent,scope)
            self.assertEqual(p.read_bytes(),b)
            self.assertEqual(p.stat().st_mode&0o777,0o400)
        self.assertEqual(self.fake.observed,[("GET",url,"Bearer inert" if url!=self.blob else None) for url in self.routes])

    def test_missing_mismatched_and_path_swapped_portable_sidecar_refuse(self):
        for name,data,matching_digest in (("none",None,False),("swapped",self.sideb,False),
               ("modified",b"wrong digest line",False),("malformed",b"wrong digest line",True)):
            with self.subTest(name=name):
                work=self.temp/name
                work.mkdir()
                archive=work/"test.zip"
                with zipfile.ZipFile(archive,"w") as f:
                    f.writestr(DMG[0],self.dmgb)
                    f.writestr(PORTABLE[0],self.portb)
                    if data is not None:
                        f.writestr(("foreign/" if name=="swapped" else "")+PORTABLE[0]+".sha256",data)
                out=work/"sealed"
                out.mkdir()
                # The real pin rejects altered bytes. Even if the byte hash
                # were changed, the sidecar content must match the portable.
                with patch.object(entry,"PORTABLE_SIDE", (PORTABLE[0]+".sha256",len(data),sha256(data).hexdigest())
                                  if matching_digest else entry.PORTABLE_SIDE):
                    with self.assertRaises(entry.Refused):
                        entry.unpack(archive,out)

    def test_repo_root_failure_has_only_stable_enum_and_cannot_stage(self):
        self.routes[entry.API]=(403,{},b"not allowed: account-labelled private value")
        with self.assertRaises(entry.StaticGateRefused) as refusal:
            entry.stage_input(self.e,self.client)
        self.assertIs(refusal.exception.stage,entry.StaticGate.REPOSITORY)
        self.assertEqual(list(self.temp.iterdir()),[self.temp/"event.json"])
        text=StringIO()
        with redirect_stdout(text):entry.fail(refusal.exception.stage)
        self.assertEqual(json.loads(text.getvalue()),{"state":"owner_b_only_unqualified_or_unsettled",
             "productAcceptance":False,"diagnosticOnly":True,"gate":"repository_root"})
        self.assertNotIn("private value",text.getvalue())

    def test_unsafe_or_missing_azure_redirect_is_never_followed(self):
        bad=[
            (302,{"Location":"https://malicious.invalid/actions-results/archive?sig=offline"},b""),
            (302,{"Location":"https://syntheticresults.blob.core.windows.net/wrong?sig=offline"},b""),
            (302,{"Location":"https://syntheticresults.blob.core.windows.net:444/actions-results/archive?sig=offline"},b""),
            (302,{"Location":"https://syntheticresults.blob.core.windows.net/actions-results/archive"},b""),
            (200,{},b"ZIP"),
        ]
        for reply in bad:
            with self.subTest(reply=reply):
                self.fake.observed.clear()
                self.routes[self.zipurl]=reply
                with self.assertRaises(entry.StaticGateRefused) as refusal:
                    entry.stage_input(self.e,self.client)
                self.assertIs(refusal.exception.stage,entry.StaticGate.DOWNLOAD)
                self.assertEqual(self.fake.observed[-1],("GET",self.zipurl,"Bearer inert"))
                self.assertNotIn(self.blob,[x[1] for x in self.fake.observed])

if __name__=="__main__":unittest.main()
