from contextlib import redirect_stdout
from hashlib import sha256
from io import StringIO
from pathlib import Path
import copy
import json
import os
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import preview as p

H="b"*40
G={"version":"27.0.1","build":"26A434","arch":"arm64","image":"20261216.0451.1"}
V="24.22.2"
B="1.4.4"

def context():
    e={"GITHUB_SHA":H,"GITHUB_WORKFLOW_SHA":H,"CRW36_PRODUCT_DIRECT_ROOT_APPROVED_HEAD":H,"GITHUB_ACTIONS":"true",
       "RUNNER_ENVIRONMENT":"github-hosted","RUNNER_OS":"macOS","RUNNER_ARCH":"ARM64","GITHUB_REPOSITORY":p.REPO,
       "GITHUB_REPOSITORY_ID":"1442411350","GITHUB_ACTOR":"danvilig","GITHUB_ACTOR_ID":"230506945",
       "GITHUB_TRIGGERING_ACTOR":"danvilig","GITHUB_REF":p.REF,"GITHUB_RUN_ATTEMPT":"1","GITHUB_JOB":"product_dmg_preview_once",
       "GITHUB_EVENT_NAME":"push","ImageVersion":G["image"],
       "GITHUB_WORKFLOW_REF":f"{p.REPO}/.github/workflows/crw36-product-preview.yml@{p.REF}"}
    event={"ref":p.REF,"before":"0"*40,"after":H,"created":True,"forced":False,"deleted":False,
           "repository":{"id":1442411350},"sender":{"id":230506945}}
    return e,event

def receipts(d="a"*64,counts=(700,701,702),passed=True):
    c={"dmgIntegrityAndMount":True,"relocatedApplicationAndRuntimeSignatures":True,"finderLayoutAndBackground":{"points":4},
       "installedGatewayAndPty":True,"minimumSystemVersion":"15.0"}
    c["installedDesktopLaunchUiAndLifecycle" if passed else "installedDesktopLaunchAndLifecycle"]=True
    check={"status":"passed" if passed else "failed","sourceCommit":H,"installer":p.PKG+".dmg",
           "sha256":d,"system":G|{"major":27,"expectedMajor":27},"checks":c}
    if not passed:check["failureCode"]="MACOS_VISIBLE_COMPOSITE"
    life={"closeAndMinimizeReopen":True,"quitWithGatewayContinuity":True,"relaunchAndCleanUninstall":True,
          "sidebarInkPixels":counts[0],"reopenedSidebarInkPixels":{"close":counts[1],"minimize":counts[2]}}
    return check,life

class Preview(unittest.TestCase):
    def test_reject_wrong_actor_ref_runner_or_repeat_before_work(self):
        e,ev=context()
        self.assertEqual(p.check_context(e,ev),H)
        for key,value in (("GITHUB_ACTOR","fork"),("GITHUB_REF","refs/heads/develop"),("GITHUB_RUN_ATTEMPT","2"),
                          ("RUNNER_ENVIRONMENT","self-hosted"),("CRW36_PRODUCT_DIRECT_ROOT_APPROVED_HEAD","")):
            with self.subTest(key=key),self.assertRaises(ValueError):p.check_context(e|{key:value},ev)
        for change in ({"created":False},{"forced":True},{"before":H},{"after":p.BASE}):
            with self.subTest(change=change),self.assertRaises(ValueError):p.check_context(e,ev|change)

    def test_pass_does_not_claim_mac15_packaging_and_counts_all_phases(self):
        a,b=receipts()
        r=p.classify(a,b,0,G,H,"a"*64,"b"*64,False)
        self.assertEqual(r["state"],"mac27_built_candidate_passed_stock_installer")
        self.assertIs(r["officialMac15BuiltAcceptance"],False)
        self.assertEqual(r["sidebarPixels"],{"initial":700,"reopen":701,"restore":702})

    def test_baseline_shape_requires_exact_inner_42_and_stock_cleanup_checks(self):
        a,b=receipts(counts=(0,0,0),passed=False)
        r=p.classify(a,b,1,G,H,"a"*64,"b"*64,True)
        self.assertEqual(r["state"],"mac27_built_candidate_visible_composite_failed")
        for code,inner in ((0,True),(1,False),(42,True)):
            with self.assertRaises(ValueError):p.classify(a,b,code,G,H,"a"*64,"b"*64,inner)
        for obj,change in ((a,{"sha256":"f"*64}),(a,{"sourceCommit":p.BASE}),(b,{"relaunchAndCleanUninstall":False}),
                           (b,{"sidebarInkPixels":True}),(b,{"reopenedSidebarInkPixels":{"close":0}})):
            x,y=copy.deepcopy((a,b))
            (x if obj is a else y).update(change)
            with self.subTest(change=change),self.assertRaises((ValueError,KeyError)):
                p.classify(x,y,1,G,H,"a"*64,"b"*64,True)

    def test_raw_cleanup_tree_rejects_a_symlink_or_simulated_mount_without_deleting_anything(self):
        for mode in ("symlink","mount"):
            with self.subTest(mode=mode),tempfile.TemporaryDirectory() as d:
                root=Path(d).resolve()
                workspace=root/"raw";workspace.mkdir()
                outside=root/"unrelated";outside.mkdir();(outside/"sentinel").touch()
                item=workspace/"unexpected"
                if mode=="symlink":item.symlink_to(outside,target_is_directory=True)
                else:item.mkdir()
                ismount=os.path.ismount
                with patch.object(p.os.path,"ismount",side_effect=lambda x:x==item if mode=="mount" else ismount(x)):
                    with self.assertRaises(ValueError):p.private_tree(workspace,root.stat().st_dev)
                self.assertTrue((outside/"sentinel").exists())
                self.assertTrue(item.exists())

    def test_private_stock_entry_fixture_and_exact_cleanup(self):
        for fail in (False,True):
            with self.subTest(timeout=fail),tempfile.TemporaryDirectory() as d:
                d=Path(d).resolve(); root=d/"checkout"; root.mkdir(); runner=d/"runner"; runner.mkdir()
                prefixes=d/"exec"; (prefixes/"bin").mkdir(parents=True); (prefixes/"include/node").mkdir(parents=True)
                node=prefixes/"bin/node"; (prefixes/"include/node/node.h").touch()
                (root/".node-version").write_text(V);(root/".bun-version").write_text(B)
                e,event=context();eventfile=d/"push.json";eventfile.write_text(json.dumps(event))
                e|={"GITHUB_EVENT_PATH":str(eventfile),"GITHUB_WORKSPACE":str(root),"RUNNER_TEMP":str(runner),
                    "GH_TOKEN":"should-never-enter-child","GITHUB_TOKEN":"ditto","PATH":"/usr/bin:/bin"}
                versions={("/usr/bin/git","rev-parse","HEAD"):H,("/usr/bin/git","rev-parse","HEAD^"):p.BASE,
                  ("/usr/bin/git","status","--porcelain"):"",("/usr/bin/sw_vers","-productVersion"):G["version"],
                  ("/usr/bin/sw_vers","-buildVersion"):G["build"],("/usr/bin/uname","-m"):G["arch"],
                  (str(node),"-v"):"v"+V,("bun","--version"):B,("go","env","GOVERSION"):"go1.27.3"}
                seen=[]
                def fixture(argv,*,cwd,env,stdout,stderr,timeout,check):
                    self.assertEqual(cwd,root)
                    self.assertNotIn("GH_TOKEN",env);self.assertNotIn("GITHUB_TOKEN",env)
                    self.assertEqual(env["CODEX_WEBUI_EXPECT_MACOS_MAJOR"],"27")
                    self.assertEqual(env["npm_config_nodedir"],str(prefixes))
                    self.assertEqual(Path(env["TMPDIR"]).parent.parent,runner)
                    seen.append(tuple(argv))
                    if argv==["bun","scripts/package-platform.ts"]:
                        artifacts=root/".artifacts"; build=artifacts/"release";build.mkdir(parents=True)
                        if fail:raise subprocess.TimeoutExpired(argv,timeout)
                        self.assertEqual(Path(env["TMPDIR"]).name,"test-temp")
                        self.assertEqual(Path(env["PATH"].split(os.pathsep)[0]).name,"stock-swift-path")
                        calls=Path(env["CRW36_SWIFT_CALLS"])
                        call=calls/"call-1234abcd";call.mkdir(0o700)
                        (call/"scratch").mkdir(0o700)
                        (call/"waited.json").write_text(json.dumps({"exit":0,"bytes":10,"source":"b"*64}))
                        for ext in (".dmg",".tar.gz"):
                            b=("inert"+ext).encode(); f=build/(p.PKG+ext);f.write_bytes(b)
                            f.with_name(f.name+".sha256").write_text(f"{sha256(b).hexdigest()}  {f.name}\n")
                        a,b=receipts(sha256(b"inert.dmg").hexdigest())
                        a["not_public"]="untrusted fixture"
                        (artifacts/"macos-installation-check.json").write_text(json.dumps(a))
                        (artifacts/"macos-desktop-lifecycle.json").write_text(json.dumps(b))
                        (artifacts/"macos-private.png").write_bytes(b"not real pixels but never public")
                    return subprocess.CompletedProcess(argv,0)
                out=StringIO()
                with patch.object(p,"ROOT",root),patch.object(p,"STOCK",{}),patch.object(p.sys,"platform","darwin"),\
                     patch.dict(os.environ,e,clear=True),patch.object(p.os,"umask",return_value=0),\
                     patch.object(p.shutil,"which",side_effect=lambda x,**k:"/usr/bin/swift" if x=="swift" else str(prefixes/"bin"/x)),\
                     patch.object(p.subprocess,"check_output",side_effect=lambda args,**k:versions[args]),\
                     patch.object(p.subprocess,"run",side_effect=fixture),redirect_stdout(out):
                    if fail:
                        with self.assertRaises(subprocess.TimeoutExpired):p.run()
                    else:self.assertEqual(p.run(),0)
                self.assertEqual(seen,[("bun","install","--frozen-lockfile"),("npm","rebuild","node-pty"),
                    (str(node),"--test","tests/unit/macos-window-direct-root.test.mjs"),("bun","scripts/package-platform.ts")])
                if fail:
                    self.assertEqual(out.getvalue(),"")
                    self.assertTrue((root/".artifacts").exists())
                else:
                    result=json.loads(out.getvalue())
                    self.assertEqual(result["state"],"mac27_built_candidate_passed_stock_installer")
                    self.assertNotIn("untrusted fixture",out.getvalue())
                    self.assertFalse((root/".artifacts").exists())
                    self.assertFalse(any(runner.iterdir()))

if __name__=="__main__":unittest.main()
