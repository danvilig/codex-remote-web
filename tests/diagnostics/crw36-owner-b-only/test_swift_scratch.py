from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import swift_scratch as s

def receipt(calls):
    call=calls/"call-1234abcd";call.mkdir(0o700)
    scratch=call/"scratch";scratch.mkdir(0o700)
    rd=scratch/"TemporaryDirectory.abc123";rd.mkdir(0o700)
    body=s.SCRIPT_PREFIX+b"import Foundation\n"
    (rd/"main.swift").write_bytes(body)
    proof=call/"waited.json"
    proof.write_text(json.dumps({"exit":0,"bytes":len(body),"source":sha256(body).hexdigest()}))
    return call,scratch,rd,proof

class CompilerScratch(unittest.TestCase):
    def test_deterministic_known_and_empty_or_real_private_unlink(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d).resolve(); calls=root/"swift-calls";calls.mkdir(0o700)
            _,scratch,_,_=receipt(calls)
            empty=scratch/"TemporaryDirectory.zxy987";empty.mkdir(0o700)
            (empty/".keep-directory").touch()
            plan=s.plan_cleanup(calls,root)
            s.remove_known(plan)
            self.assertFalse(calls.exists())
            self.assertTrue(root.exists())

    def test_unknown_item_symlink_hardlink_unreaped_wrong_owner_and_mount_fail_closed(self):
        for case in ("unknown","bad_source","symlink","hardlink","unreaped","mounted","wrong_mode","unowned"):
            with self.subTest(case=case),tempfile.TemporaryDirectory() as d:
                root=Path(d).resolve(); calls=root/"swift-calls";calls.mkdir(0o700)
                _,_,rd,proof=receipt(calls)
                outside=root/"unrelated";outside.write_bytes(b"preserve")
                original_ismount=os.path.ismount
                if case=="unknown":(rd/"unknown.dat").touch()
                if case=="bad_source":(rd/"main.swift").write_bytes(b"not validated source")
                if case=="symlink":
                    (rd/"main.swift").unlink();(rd/"main.swift").symlink_to(outside)
                if case=="hardlink":
                    (rd/"main.swift").unlink();os.link(outside,rd/"main.swift")
                if case=="unreaped":proof.unlink()
                if case=="wrong_mode":rd.chmod(0o755)
                getuid=os.getuid
                with patch.object(s.os.path,"ismount",side_effect=lambda p: p==rd if case=="mounted" else original_ismount(p)),\
                     patch.object(s.os,"getuid",side_effect=lambda: getuid()+1 if case=="unowned" else getuid()):
                    with self.assertRaises((OSError,ValueError)):s.plan_cleanup(calls,root)
                self.assertEqual(outside.read_bytes(),b"preserve")
                self.assertTrue(calls.exists())
                self.assertTrue(rd.exists())

    @unittest.skipUnless(sys.platform=="darwin" and os.environ.get("CRW36_TEST_REAL_INERT_SWIFT")=="1",
                      "explicit local, no-GUI real inert Swift probe")
    def test_real_inert_swift_partition_and_reap(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d).resolve(); calls=root/"swift-calls";calls.mkdir(0o700)
            work=root/"ordinary-test-tmp";work.mkdir(0o700)
            cache=root/"cache";cache.mkdir(0o700)
            env=dict(os.environ)|{"TMPDIR":str(work),"CLANG_MODULE_CACHE_PATH":str(cache)}
            args=["-e","import AppKit; import Foundation; print(\"inert Swift; no WindowServer or NSApplication\")"]
            code=s.invoke(calls,args,env)
            self.assertEqual(code,0)
            # Swift version may clean its own leaves in future; exact
            # waited receipt is required whether zero or two leaves remain.
            self.assertTrue(list(calls.glob("call-*/waited.json")))
            self.assertEqual(list(work.iterdir()),[])
            plan=s.plan_cleanup(calls,root)
            print("Known real compiler-owned files settled:",sum(f.name!="waited.json" for f,_ in plan[1]))
            s.remove_known(plan)
            self.assertFalse(calls.exists())
            self.assertEqual(list(work.iterdir()),[])

if __name__=="__main__":unittest.main()
