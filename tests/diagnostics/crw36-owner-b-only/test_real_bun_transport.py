"""Optional pinned Bun closure and reason separation, never starts CRW."""
import os
from pathlib import Path
import shutil
import subprocess
import unittest

from entry import StaticGate, StaticGateRefused, qualify_installer_stdout
from test_installed_entry import GUEST

class RealBunTransport(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("CRW36_TEST_BUN_BIN"),"opt-in verified Bun executable")
    def test_exact_transport_wait_timer_cleanup_and_parent(self):
        bun=Path(os.environ["CRW36_TEST_BUN_BIN"])
        node=Path(shutil.which("node"))
        self.assertTrue(bun.is_absolute() and node.is_absolute())
        self.assertEqual(subprocess.check_output([bun,"--version"],timeout=5,text=True).strip(),"1.4.4")
        fixture=Path(__file__).resolve().parent.parent/"crw36-installed"/"custody-bun.fixture.mjs"
        expected={
          "timer":("native_timeout",None),"stderr_only":("native_wire",None),
          "early_native":("native_executable",None),"bad_nonce":("native_nonce_receipt",None),
          "cleanup_native":("cleanup_gateway","observe_family"),"installer_absence":("installer_absence",None)}
        for mode in ("valid","parent_recheck",*expected):
            with self.subTest(mode=mode):
                p=subprocess.run([bun,fixture,mode,node],text=True,timeout=10,capture_output=True)
                self.assertEqual(p.returncode,1)
                self.assertIn("Deliberate: installed diagnostic is not ordinary acceptance",p.stderr)
                self.assertEqual(len(p.stdout.strip().splitlines()),1)
                if mode=="valid":
                    row=qualify_installer_stdout(p.stdout,GUEST)
                    self.assertEqual(row["diagnosticStage"],"native_qualified")
                    self.assertEqual(len(row["counts"]),3)
                    self.assertNotIn("custodyNonce",p.stdout)
                else:
                    with self.assertRaises(StaticGateRefused) as fail:qualify_installer_stdout(p.stdout,GUEST)
                    if mode=="parent_recheck":self.assertIs(fail.exception.stage,StaticGate.RECHECK)
                    else:
                        self.assertIs(fail.exception.stage,StaticGate.RECEIPT)
                        self.assertEqual((fail.exception.detail,fail.exception.prior),expected[mode])
                        self.assertNotIn('"counts"',p.stdout)

if __name__=="__main__":unittest.main()
