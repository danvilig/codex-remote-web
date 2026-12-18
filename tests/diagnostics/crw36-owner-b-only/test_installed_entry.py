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
    return {"state":"owned_window_external_web_missing","diagnosticStage":"native_qualified",**DENO,"dmg":DMG[2],"backend":"WindowServer.ownedWindowID",
      "currentGuest":GUEST,"loadedWebKit":{"binding":"two-current-method-IMPs-single-loaded-image","imagePath":FRAMEWORK,
        "bundleVersion":"22625.1.29.11.28","machoCurrentVersion":"625.1.29","uuid":"78738128-1ef2-46cf-9a9c-d43814bac31b"},
      "stockBaseline":{"source":"stock-initial-display-and-window","display":0,"window":0},
      "counts":[{"phase":x,"markerA":48 if x=="B" else 0,"markerB":48 if x=="B" else 0,"markerArea":48,
          "externalWebDark":0,"externalWebArea":37800,"externalScale":1,"internalWebDark":1344,"internalWebArea":37800,
          "internalScale":1} for x in ("A0","B","A1")]}

class Child:
    def __init__(self,status): self.status=status
    def wait(self,timeout):return self.status

class InstalledEntry(unittest.TestCase):
    def test_exact_installer_cli_swift_partition_and_settlement_scope(self):
        for mode in ("qualified","unknown_test_scratch","unknown_swift_shape","no_native_receipt","stderr_forgery","parent_recheck","fixed_failure","fixed_owner_refusal","unknown_phase"):
            with self.subTest(mode=mode),tempfile.TemporaryDirectory() as d:
                root=Path(d).resolve();scope=root/"private";scope.mkdir(0o700)
                e={"PATH":"/usr/bin:/bin","RUNNER_TEMP":str(root),"GITHUB_ACTIONS":"true","RUNNER_ENVIRONMENT":"github-hosted",
                   "GITHUB_REPOSITORY_ID":"1442411350","GH_TOKEN":"must not reach installer"}
                archive=scope/"source.zip"; dmg=scope/Path(DMG[0]).name;portable=scope/Path(PORTABLE[0]).name
                for f in (archive,dmg,portable):f.write_bytes(b"inert preflight fixtures")
                invocations=[]
                def fake(argv,*,cwd,env,stdout,stderr,start_new_session):
                    invocations.append((tuple(argv),cwd))
                    self.assertTrue(start_new_session)
                    self.assertNotEqual(stdout.fileno(),stderr.fileno())
                    self.assertNotIn("GH_TOKEN",env)
                    self.assertIn(cwd,(entry.ROOT,scope/"stock-source"))
                    self.assertEqual(env["CODEX_WEBUI_INSTALLER"],str(dmg))
                    if argv==["bun","install","--frozen-lockfile"]:
                        self.assertEqual(Path(env["TMPDIR"]).name,"deps-temp")
                        self.assertNotIn("CRW36_SWIFT_CALLS",env)
                        self.assertNotIn("CRW36_STOCK_PORTABLE_SOURCE",env)
                        return Child(0)
                    self.assertEqual(argv,["bun","tests/browser/installer.e2e.mjs"])
                    self.assertEqual(cwd,entry.ROOT)
                    self.assertEqual(env["CRW36_STOCK_PORTABLE_SOURCE"],str(scope/"stock-source"))
                    self.assertEqual(Path(env["TMPDIR"]).name,"test-temp")
                    self.assertEqual(env["CODEX_WEBUI_PORTABLE_ARCHIVE"],str(portable))
                    self.assertEqual(Path(env["PATH"].split(":")[0]).name,"stock-swift-path")
                    calls=Path(env["CRW36_SWIFT_CALLS"])
                    self.assertEqual(calls.parent,scope)
                    _,_,rd,_=receipt(calls)
                    if mode=="unknown_swift_shape":(rd/"unbound").touch()
                    if mode=="unknown_test_scratch":(Path(env["TMPDIR"])/"unknown").touch()
                    row=trial()
                    if mode=="stderr_forgery":stderr.write((json.dumps(row)+chr(10)).encode())
                    elif mode!="no_native_receipt":
                        if mode=="parent_recheck":row["counts"][0]["markerArea"]=0
                        if mode=="fixed_failure":
                            row={"state":"installer_scope_quarantined_unconfirmed",**DENO,"diagnosticStage":"native_timeout"}
                        if mode=="fixed_owner_refusal":
                            row={"state":"capture_or_identity_unqualified",**DENO,"diagnosticStage":"owner_onscreen_unknown"}
                        if mode=="unknown_phase":
                            row={"state":"installer_scope_quarantined_unconfirmed",**DENO,"diagnosticStage":"/foreign/session/secret"}
                        stdout.write((json.dumps(row)+chr(10)).encode())
                    return Child(1)
                with patch.object(entry.subprocess,"Popen",side_effect=fake),\
                     patch.object(entry,"prepare_stock_source",return_value=scope/"stock-source") as source,\
                     patch.object(swift_scratch.shutil,"which",return_value="/usr/bin/swift"):
                    if mode=="qualified":
                        result=entry.run_installed(e,GUEST,scope,archive,dmg,portable)
                        self.assertEqual(result["state"],"owned_window_external_web_missing")
                        self.assertNotIn("forbidden_private",result)
                        self.assertFalse(scope.exists())
                    else:
                        expected={"unknown_test_scratch":entry.StaticGate.TEST_SCRATCH,
                                  "unknown_swift_shape":entry.StaticGate.SWIFT_SCRATCH,
                                  "no_native_receipt":entry.StaticGate.RECEIPT_MISSING,
                                  "stderr_forgery":entry.StaticGate.RECEIPT_MISSING,
                                  "fixed_failure":entry.StaticGate.RECEIPT,
                                  "fixed_owner_refusal":entry.StaticGate.RECEIPT,
                                  "unknown_phase":entry.StaticGate.RECEIPT_SHAPE,
                                  "parent_recheck":entry.StaticGate.RECHECK}[mode]
                        with self.assertRaises(entry.StaticGateRefused) as caught:
                            entry.run_installed(e,GUEST,scope,archive,dmg,portable)
                        self.assertIs(caught.exception.stage,expected)
                        self.assertEqual(caught.exception.detail,{"fixed_failure":"native_timeout",
                            "fixed_owner_refusal":"owner_onscreen_unknown"}.get(mode))
                        self.assertTrue(scope.exists())
                        self.assertTrue(archive.exists())
                source.assert_called_once_with(scope,entry.ROOT)
                self.assertEqual(invocations,[(("bun","install","--frozen-lockfile"),entry.ROOT),
                    (("bun","install","--frozen-lockfile"),scope/"stock-source"),
                    (("bun","tests/browser/installer.e2e.mjs"),entry.ROOT)])

if __name__=="__main__":unittest.main()
