"""One new standard hosted diagnostic. Compilation and pixel verdicts are distinct."""
from contextlib import suppress
import json
import os
from pathlib import Path
import plistlib
import re
import selectors
import subprocess as sp
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(HERE))
from verify_pair import classify

BASE = "318eb0a854d45702a9a19d80847df8d85c5732bc"
REPO = "danvilig/codex-remote-web"
REF = "refs/heads/codex/crw36-owned-display-aba"
YAML = ".github/workflows/crw36-owned-display-aba.yml"
PKG = "tests/diagnostics/crw36-display-style/"
ALLOWED = {YAML} | {PKG + n for n in (
    "DisplayMain.swift", "OwnDisplayABA.swift", "run_pair.py", "verify_pair.py", "README.md"
)}
OLD = ROOT / "tests/diagnostics/crw36-owned"
LIB = ("CanonicalScore", "OwnedEntryGate", "OwnedFixture", "OwnedWindowCapture", "TrustedConsoleGate", "Verdict")
EXPECTED = dict(CI="true", GITHUB_ACTIONS="true", RUNNER_ENVIRONMENT="github-hosted", RUNNER_OS="macOS",
                RUNNER_ARCH="ARM64", GITHUB_REPOSITORY=REPO, GITHUB_ACTOR="danvilig", GITHUB_REF=REF,
                GITHUB_WORKFLOW_REF=f"{REPO}/{YAML}@{REF}", GITHUB_EVENT_NAME="push",
                GITHUB_RUN_ATTEMPT="1", GITHUB_JOB="owned_display_once")
CHILD_KEYS = tuple(EXPECTED) + ("GITHUB_RUN_ID", "GITHUB_SHA", "GITHUB_WORKFLOW_SHA")
DISPOSITIONS = {"captureAccessUnavailable", "ownedWindowUnavailable", "exactDisplayUnavailable", "invalidEvidence",
                "frameworkUnavailable", "runtimeUnavailable", "consoleUnavailable", "fixtureUnavailable"}
BUNDLE = "local.crw.ci.owned-display-aba"


def report(stage, outcome, **fields):
    print(json.dumps(dict(stage=stage, outcome=outcome, productAcceptance=False, **fields), separators=(",", ":")),
          flush=True)


def require(condition):
    if not condition:
        raise ValueError("diagnostic gate")


def clipped_env(td):
    return dict(PATH="/usr/bin:/bin:/usr/sbin:/sbin", HOME=str(td), TMPDIR=str(td), LC_ALL="C")


def cmd(args, env, timeout=10):
    return sp.check_output(args, stdin=sp.DEVNULL, stderr=sp.DEVNULL, cwd=ROOT, env=env,
                           timeout=timeout, text=True).strip()


def admit(e):
    require(all(e.get(key) == value for key, value in EXPECTED.items()) and os.geteuid() > 0)
    head = e.get("GITHUB_SHA", "")
    require(re.fullmatch(r"[0-9a-f]{40}", head) and e.get("GITHUB_WORKFLOW_SHA") == head
            and re.fullmatch(r"[0-9]{1,24}", e.get("GITHUB_RUN_ID", "")))
    with Path(e["GITHUB_EVENT_PATH"]).open("rb") as f:
        event_bytes = f.read(262145)
    require(len(event_bytes) <= 262144)
    event = json.loads(event_bytes)
    require(event["repository"]["full_name"] == REPO and event["repository"]["private"] is False
            and event["ref"] == REF and event["before"] == "0" * 40 and event["after"] == head
            and event["created"] is True and event["deleted"] is False and event["forced"] is False)
    git_env = dict(PATH="/usr/bin:/bin:/usr/sbin:/sbin", LC_ALL="C",
                   GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null")
    def git(*args):
        return cmd(["/usr/bin/git", "-C", str(ROOT), *args], git_env)
    require(git("rev-list", "--parents", "-n1", "HEAD") == f"{head} {BASE}")
    require(git("status", "--porcelain=v1", "--untracked-files=no") == "")
    diff = git("diff", "--no-relative", "--name-status", "--no-renames", BASE, head).splitlines()
    require(sorted(diff) == ["A\t" + name for name in sorted(ALLOWED)])
    for name in ALLOWED:
        path = ROOT / name
        require(path.is_file() and not path.is_symlink())
    return {k: e[k] for k in CHILD_KEYS}


def build(td, env):
    sdk = cmd(["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-version"], env)
    require(re.fullmatch(r"27\.[0-9]+(\.[0-9]+)?", sdk))
    bundle = td / "DisplayABA.app"
    contents = bundle / "Contents"
    out = contents / "MacOS" / "display-aba"
    out.parent.mkdir(parents=True)
    with (contents / "Info.plist").open("wb") as f:
        plistlib.dump(dict(CFBundleIdentifier=BUNDLE, CFBundleExecutable=out.name,
                            CFBundleName="CRW Own Display Diagnostic", CFBundlePackageType="APPL",
                            CFBundleVersion="1", LSMinimumSystemVersion="15.0", NSHighResolutionCapable=True), f)
    swift = [str(OLD / (s + ".swift")) for s in LIB] + [str(HERE / s) for s in ("OwnDisplayABA.swift", "DisplayMain.swift")]
    cmd(["/usr/bin/xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", "-O", "-warnings-as-errors",
         "-swift-version", "5", "-target", "arm64-apple-macosx15.0", "-module-cache-path", str(td / "modulecache"),
         *swift, "-o", str(out)], env, timeout=115)
    cmd(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(bundle)], env, timeout=12)
    cmd(["/usr/bin/codesign", "--verify", "--strict", str(bundle)], env, timeout=12)
    return out, sdk


def bounded(argv, env, seconds=33):
    """One child, one scalar line, no stderr/image artifact and no retry."""
    end = time.monotonic() + seconds
    child = sp.Popen(argv, stdin=sp.DEVNULL, stdout=sp.PIPE, stderr=sp.DEVNULL, env=env)
    data = bytearray()
    try:
        with selectors.DefaultSelector() as sel:
            sel.register(child.stdout, selectors.EVENT_READ)
            while True:
                left = end - time.monotonic()
                if left <= 0 or not sel.select(left):
                    raise TimeoutError
                buf = os.read(child.stdout.fileno(), min(4096, 4097 - len(data)))
                if not buf:
                    break
                data.extend(buf)
                require(len(data) <= 4096)
        return child.wait(timeout=max(0, end - time.monotonic())), bytes(data)
    finally:
        child.stdout.close()
        if child.poll() is None:
            with suppress(ProcessLookupError):
                child.kill()
            child.wait(timeout=3)


def interpret(rc, data):
    if rc == 74 and not data:
        return "captureGate", "childDeadline", None
    require(data.endswith(b"\n") and data.count(b"\n") == 1)
    receipt = json.loads(data)
    require(type(receipt) is dict and receipt.keys() == {"disposition", "internalPaint", "samples"})
    d = receipt["disposition"]
    if (rc == 70 and type(d) is str and d in DISPOSITIONS and
            receipt["internalPaint"] is False and receipt["samples"] == []):
        return "captureGate", d, None
    require(rc == 0 and d == "complete" and type(receipt["internalPaint"]) is bool
            and type(receipt["samples"]) is list and len(receipt["samples"]) == 3)
    verdict = classify(receipt)
    if verdict == "inconclusive":
        return "pixels", "inconclusive", None
    return "pixels", verdict, receipt


def hosted():
    try:
        child_env = admit(os.environ)
    except (KeyError, OSError, TypeError, ValueError, sp.SubprocessError):
        report("admission", "refused")
        return 64
    with tempfile.TemporaryDirectory(prefix="crw36-display-aba-") as tmp:
        td = Path(tmp)
        env = clipped_env(td)
        try:
            binary, sdk = build(td, env)
        except (OSError, ValueError, sp.SubprocessError):
            report("compile", "failedOrTimedOut")
            return 65
        report("compile", "appleSDKBuiltAndAdHocVerified", sdk=sdk)
        try:
            rc, data = bounded([str(binary), "--hosted-display-aba-once"], env | child_env)
            stage, outcome, evidence = interpret(rc, data)
        except (TimeoutError, sp.TimeoutExpired):
            report("captureGate", "wrapperDeadline")
            return 70
        except (OSError, ValueError, TypeError):
            report("captureGate", "invalidOrUnavailableReceipt")
            return 70
        report(stage, outcome, **({"evidence": evidence} if evidence is not None else {}))
        return 0 if evidence is not None else 70


def offline():
    # Real argv/pipe/deadline checks with inert Python children; never invokes a Mac or UI tool.
    py = [sys.executable, "-I", "-c"]
    env = {"PATH": os.defpath}
    ch = b'{"disposition":"consoleUnavailable","internalPaint":false,"samples":[]}\n'
    require(bounded(py + ["import os,sys; assert sys.argv[1:]==['--hosted-display-aba-once']; "
                          "assert 'GH_TOKEN' not in os.environ; print(" + repr(ch.decode().strip()) + ");sys.exit(70)",
                          "--hosted-display-aba-once"], env) == (70, ch))
    require(interpret(70, ch) == ("captureGate", "consoleUnavailable", None))
    require(interpret(74, b"") == ("captureGate", "childDeadline", None))
    from verify_pair import fixture
    malformed_control = fixture(internalPaint=False)
    require(interpret(0, (json.dumps(malformed_control) + "\n").encode())
            == ("pixels", "inconclusive", None))
    for bad in [(0, ch), (70, ch + ch), (70, ch[:-1])]:
        try:
            interpret(*bad)
        except (TypeError, ValueError):
            continue
        raise AssertionError("malformed receipt accepted")
    try:
        bounded(py + ["print('X' * 4097)"], env)
    except ValueError:
        pass
    else:
        raise AssertionError("overflow accepted")
    try:
        bounded(py + ["import time; time.sleep(30)"], env, seconds=0.15)
    except (TimeoutError, sp.TimeoutExpired):
        pass
    else:
        raise AssertionError("sleeping child exceeded deadline")
    print("9/9 process/receipt controls passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--offline-self-test"]:
        offline()
    elif sys.argv[1:] == ["--hosted-once"]:
        sys.exit(hosted())
    else:
        sys.exit(64)
