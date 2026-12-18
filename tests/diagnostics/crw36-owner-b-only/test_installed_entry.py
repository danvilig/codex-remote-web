"""Exercise exact outer B CLI and custody path without starting stock or GUI."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import entry
from gates import DMG, DENO, FRAMEWORK, PORTABLE
import swift_scratch
from test_swift_scratch import receipt

GUEST={"arch":"arm64","build":"26A434","os":"27.0.1","image":"20261216.0451.1"}

def trial():
    return {"state":"owned_window_external_web_missing",**DENO,"dmg":DMG[2],"backend":"WindowServer.ownedWindowID",
      "currentGuest":GUEST,"loadedWebKit":{"binding":"two-current-method-IMPs-single-loaded-image","imagePath":FRAMEWORK,
        "bundleVersion":"22625.1.29.11.28","machoCurrentVersion":"625.1.29","uuid":"78738128-1ef2-46cf-9a9c-d43814bac31b"},
      "counts":[{"phase":x,"markerA":48 if x=="B" else 0,"markerB":48 if x=="B" else 0,"markerArea":48,
          "externalWebDark":0,"externalWebArea":37800,"externalScale":1,"internalWebDark":1344,"internalWebArea":37800,
          "internalScale":1} for x in ("A0","B","A1")],"forbidden_private":"fixture only"}

class Child:
    def __init__(self,status): self.status=status
    def wait(self,timeout):return self.status

class InstalledEntry(unittest.TestCase):
    def test_exact_installer_cli_swift_partition_and_settlement_scope(self):
        for mode in ("qualified","unknown_test_scratch","unknown_swift_shape","no_native_receipt"):
            with self.subTest(mode=mode),tempfile.TemporaryDirectory() as d:
                root=Path(d).resolve();scope=root/"private";scope.mkdir(0o700)
                e={"PATH":"/usr/bin:/bin","RUNNER_TEMP":str(root),"GITHUB_ACTIONS":"true","RUNNER_ENVIRONMENT":"github-hosted",
                   "GITHUB_REPOSITORY_ID":"1442411350","GH_TOKEN":"must not reach installer"}
                archive=scope/"source.zip"; dmg=scope/Path(DMG[0]).name;portable=scope/Path(PORTABLE[0]).name
                for f in (archive,dmg,portable):f.write_bytes(b"inert preflight fixtures")
                invocations=[]
                def fake(argv,*,cwd,env,stdout,stderr,start_new_session):
                    invocations.append(tuple(argv))
                    self.assertTrue(start_new_session)
                    self.assertIs(stderr,subprocess.STDOUT)
                    self.assertNotIn("GH_TOKEN",env)
                    self.assertEqual(cwd,entry.ROOT)
                    self.assertEqual(env["CODEX_WEBUI_INSTALLER"],str(dmg))
                    if argv==["bun","install","--frozen-lockfile"]:
                        self.assertEqual(Path(env["TMPDIR"]).name,"deps-temp")
                        self.assertNotIn("CRW36_SWIFT_CALLS",env)
                        return Child(0)
                    self.assertEqual(argv,["bun","tests/browser/installer.e2e.mjs"])
                    self.assertEqual(Path(env["TMPDIR"]).name,"test-temp")
                    self.assertEqual(env["CODEX_WEBUI_PORTABLE_ARCHIVE"],str(portable))
                    self.assertEqual(Path(env["PATH"].split(":")[0]).name,"stock-swift-path")
                    calls=Path(env["CRW36_SWIFT_CALLS"])
                    self.assertEqual(calls.parent,scope)
                    _,_,rd,_=receipt(calls)
                    if mode=="unknown_swift_shape":(rd/"unbound").touch()
                    if mode=="unknown_test_scratch":(Path(env["TMPDIR"])/"unknown").touch()
                    if mode!="no_native_receipt":stdout.write((json.dumps(trial())+"\n").encode())
                    return Child(1)
                with patch.object(entry.subprocess,"Popen",side_effect=fake),\
                     patch.object(swift_scratch.shutil,"which",return_value="/usr/bin/swift"):
                    if mode=="qualified":
                        result=entry.run_installed(e,GUEST,scope,archive,dmg,portable)
                        self.assertEqual(result["state"],"owned_window_external_web_missing")
                        self.assertNotIn("forbidden_private",result)
                        self.assertFalse(scope.exists())
                    else:
                        expected={"unknown_test_scratch":entry.StaticGate.TEST_SCRATCH,
                                  "unknown_swift_shape":entry.StaticGate.SWIFT_SCRATCH,
                                  "no_native_receipt":entry.StaticGate.RECEIPT}[mode]
                        with self.assertRaises(entry.StaticGateRefused) as caught:
                            entry.run_installed(e,GUEST,scope,archive,dmg,portable)
                        self.assertIs(caught.exception.stage,expected)
                        self.assertTrue(scope.exists())
                        self.assertTrue(archive.exists())
                self.assertEqual(invocations,[("bun","install","--frozen-lockfile"),("bun","tests/browser/installer.e2e.mjs")])

if __name__=="__main__":unittest.main()
