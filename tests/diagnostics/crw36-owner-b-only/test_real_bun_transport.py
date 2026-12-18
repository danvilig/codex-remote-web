"""Optional pinned Bun closure and reason separation, never starts CRW."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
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

    @unittest.skipUnless(os.environ.get("CRW36_TEST_BUN_BIN"),"opt-in verified Bun executable")
    def test_stock_bun_hdiutil_seam_is_once_then_private_path_readback(self):
        bun=Path(os.environ["CRW36_TEST_BUN_BIN"])
        self.assertTrue(bun.is_absolute())
        fixture=Path(__file__).resolve().parent.parent/"crw36-installed"/"stock-detach-bun.fixture.mjs"
        for mode,returncode,attempts in (("ok",0,1),("busy",0,2),("nonbusy",64,1),("replace",64,1),
                                         ("before",64,0),("unknown",64,0),("retry_replaced",64,1),("retry_parent",64,1)):
            with self.subTest(mode=mode),tempfile.TemporaryDirectory() as d:
                root=Path(d).resolve()
                (root/"inert-fixture").touch()
                (root/"mount").mkdir(mode=0o700)
                tool=root/"hdiutil"
                tool.write_text('''#!/bin/sh
set -eu
[ "$#" = 2 ] && [ "$1" = detach ] && [ "$2" = "$CRW_INERT_ROOT/mount" ]
touch "$CRW_INERT_ROOT/attempts"
printf x >> "$CRW_INERT_ROOT/attempts"
case "$CRW_INERT_MODE" in
    busy)
      if [ ! -f "$CRW_INERT_ROOT/busy_once" ]; then
        touch "$CRW_INERT_ROOT/busy_once"
        echo 'hdiutil: detach failed - Resource busy' >&2
        exit 1
      fi ;;
    retry_replaced|retry_parent)
      if [ "$CRW_INERT_MODE" = retry_replaced ]; then printf replacement > "$CRW_INERT_ROOT/state"
      else printf parent_changed > "$CRW_INERT_ROOT/state"; fi
      echo 'hdiutil: detach failed - Resource busy' >&2; exit 1 ;;
    nonbusy) echo 'other scoped failure' >&2; exit 1 ;;
    replace) mv "$2" "$CRW_INERT_ROOT/other"; mkdir -m 700 "$2" ;;
esac
printf original > "$CRW_INERT_ROOT/state"
''')
                tool.chmod(0o700)
                env={**os.environ,"PATH":str(root)+":/usr/bin:/bin","CRW_INERT_ROOT":str(root),"CRW_INERT_MODE":mode}
                r=subprocess.run([bun,fixture,root],env=env,timeout=10,capture_output=True,text=True)
                self.assertEqual(r.returncode,returncode,r.stderr)
                self.assertEqual(r.stdout.strip(),"inert-stock-detach-settled" if returncode==0 else "inert-stock-detach-unqualified")
                log=root/"attempts"
                self.assertEqual(log.read_text() if log.exists() else "","x"*attempts)
                self.assertFalse(r.stderr)

if __name__=="__main__":unittest.main()
