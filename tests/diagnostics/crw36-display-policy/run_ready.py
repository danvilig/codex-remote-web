"""Product-order diagnostic; exact direct child ownership, no LaunchServices launch."""
import json
import os
from pathlib import Path
import plistlib
import re
import selectors
import shutil
import subprocess as sp
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(HERE.parent / "crw36-display-style"))
import run_pair as prior

BASE = "3a1addabd54206f59d41829a394cd54b03b43224"
BASE_TREE = "01ca4f70f2cad35e447954988b919370c0982a45"
REF = "refs/heads/codex/crw36-owned-display-policy"
YAML = ".github/workflows/crw36-owned-display-policy.yml"
PKG = "tests/diagnostics/crw36-display-policy/"
EXPECTED = prior.EXPECTED | dict(GITHUB_REF=REF, GITHUB_WORKFLOW_REF=f"{prior.REPO}/{YAML}@{REF}",
                                 GITHUB_JOB="owned_display_policy_once")
ALLOWED = {YAML, *(PKG + f for f in ("DisplayMain.swift", "OwnedFixture.swift", "run_ready.py"))}
READINESS_STAGES = {
    "fixtureSetupUnavailable", "fixtureMetalSetup", "fixtureActivationPolicy", "fixtureActivationReadback",
    "fixtureAwaitingInitialState", "fixtureAppLoopReturned", "fixtureResponderRejected",
    "fixtureNoFinalReadback", "fixtureNativeWindow", "fixtureWindowIdentity", "fixtureGeometry",
    "fixtureDOMCallbackError", "fixtureNativeChangedAcrossDOM", "fixtureDOMMismatch",
}
LIB = tuple(prior.OLD / (name + ".swift") for name in prior.LIB if name != "OwnedFixture") + (
    HERE / "OwnedFixture.swift", HERE / "DisplayMain.swift", prior.HERE / "OwnDisplayABA.swift",
)


def admit(e):
    r = prior.require
    r(all(e.get(k) == v for k, v in EXPECTED.items()) and os.geteuid() > 0)
    head = e.get("GITHUB_SHA", "")
    r(re.fullmatch("[0-9a-f]{40}", head) and e.get("GITHUB_WORKFLOW_SHA") == head
      and re.fullmatch("[0-9]{1,24}", e.get("GITHUB_RUN_ID", "")))
    with Path(e["GITHUB_EVENT_PATH"]).open("rb") as f:
        data = f.read(262145)
    r(len(data) <= 262144)
    event = json.loads(data)
    r(event["repository"]["full_name"] == prior.REPO and event["repository"]["private"] is False
      and event["ref"] == REF and event["before"] == "0" * 40 and event["after"] == head
      and event["created"] is True and event["deleted"] is False and event["forced"] is False)
    env = dict(PATH="/usr/bin:/bin:/usr/sbin:/sbin", LC_ALL="C", GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null")

    def git(*args):
        return prior.cmd(["/usr/bin/git", "-C", str(ROOT), *args], env)

    r(git("rev-list", "--parents", "-n1", "HEAD") == f"{head} {BASE}")
    r(git("rev-parse", f"{BASE}^{{tree}}") == BASE_TREE)
    r(git("status", "--porcelain=v1", "--untracked-files=no") == "")
    diff = git("diff", "--no-relative", "--name-status", "--no-renames", BASE, head).splitlines()
    r(sorted(diff) == ["A\t" + name for name in sorted(ALLOWED)])
    r(all((ROOT / name).is_file() and not (ROOT / name).is_symlink() for name in ALLOWED))
    return {k: e[k] for k in prior.CHILD_KEYS}


def build(td, env):
    sdk = prior.cmd(["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-version"], env)
    prior.require(re.fullmatch(r"27\.[0-9]+(\.[0-9]+)?", sdk))
    bundle = td / "DisplayABA.app"
    out = bundle / "Contents" / "MacOS" / "display-aba"
    out.parent.mkdir(parents=True)
    with (bundle / "Contents" / "Info.plist").open("wb") as f:
        plistlib.dump(dict(CFBundleIdentifier=prior.BUNDLE, CFBundleExecutable=out.name,
                            CFBundleName="CRW Own Display Diagnostic", CFBundlePackageType="APPL",
                            CFBundleVersion="1", LSMinimumSystemVersion="15.0", NSHighResolutionCapable=True), f)
    prior.cmd(["/usr/bin/xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", "-O", "-warnings-as-errors",
               "-swift-version", "5", "-target", "arm64-apple-macosx15.0", "-module-cache-path", str(td / "modulecache"),
               *map(str, LIB), "-o", str(out)], env, timeout=115)
    prior.cmd(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(bundle)], env, timeout=12)
    prior.cmd(["/usr/bin/codesign", "--verify", "--strict", str(bundle)], env, timeout=12)
    return out, sdk


def interpret(rc, data):
    if rc == 70 and data.endswith(b"\n") and data.count(b"\n") == 1:
        r = json.loads(data)
        d = r.get("disposition") if type(r) is dict else None
        if type(d) is str and (d in READINESS_STAGES or re.fullmatch(r"fixtureInitialMissing_(?:[1-9]|1[0-5])", d)):
            prior.require(r.keys() == {"disposition", "internalPaint", "samples"}
                          and r["internalPaint"] is False and r["samples"] == [])
            return "captureGate", d, None
    return prior.interpret(rc, data)


class ChildSettlementUnconfirmed(Exception):
    pass


def run_exact_child(argv, env, deadline_seconds=30, reap_seconds=3):
    """Score only after wait() returns; a timed out/forced run has no score."""
    deadline = time.monotonic() + deadline_seconds
    child = sp.Popen(argv, stdin=sp.DEVNULL, stdout=sp.PIPE, stderr=sp.DEVNULL, env=env)
    data = bytearray()
    try:
        with selectors.DefaultSelector() as select:
            select.register(child.stdout, selectors.EVENT_READ)
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0 or not select.select(remaining):
                    raise TimeoutError("receipt deadline")
                part = os.read(child.stdout.fileno(), min(4096, 4097-len(data)))
                if not part:
                    break
                data.extend(part)
                prior.require(len(data) <= 4096)
        rc = child.wait(timeout=max(0, deadline-time.monotonic()))
        return rc, bytes(data)
    finally:
        try:
            child.stdout.close()
        finally:
            # Popen owns the immediate child spawned above. No process-name
            # scan, launch callback, group-wide signal, or fixture-supplied PID.
            try:
                if child.poll() is None:
                    child.kill()
            except OSError:
                # A failed probe/signal does not prove exit. Try the bounded
                # wait even if the pipe close or the kill path failed.
                pass
            finally:
                try:
                    child.wait(timeout=reap_seconds)
                except (OSError, sp.TimeoutExpired) as e:
                    raise ChildSettlementUnconfirmed("direct child not reaped") from e


def hosted():
    try:
        child_env = admit(os.environ)
    except (KeyError, OSError, TypeError, ValueError, sp.SubprocessError):
        prior.report("admission", "refused")
        return 64
    td = Path(tempfile.mkdtemp(prefix="crw36-display-policy-"))
    delete = True
    try:
        env = prior.clipped_env(td)
        try:
            binary, sdk = build(td, env)
        except (OSError, ValueError, sp.SubprocessError):
            prior.report("compile", "failedOrTimedOut")
            return 65
        prior.report("compile", "appleSDKBuiltAndAdHocVerified", sdk=sdk)
        try:
            rc, data = run_exact_child([str(binary), "--hosted-display-aba-once"], env | child_env)
        except ChildSettlementUnconfirmed:
            delete = False
            prior.report("cleanup", "directChildSettlementUnconfirmed")
            return 71
        except (TimeoutError, sp.TimeoutExpired):
            prior.report("captureGate", "wrapperDeadline")
            return 70
        except (OSError, ValueError):
            prior.report("captureGate", "launchOrReceiptError")
            return 70
        try:
            stage, outcome, evidence = interpret(rc, data)
        except (TypeError, ValueError):
            prior.report("captureGate", "invalidOrUnavailableReceipt")
            return 70
        prior.report(stage, outcome, **({"evidence": evidence} if evidence is not None else {}))
        return 0 if evidence is not None else 70
    finally:
        if delete:
            shutil.rmtree(td)


def offline():
    from verify_pair import fixture
    def encode(**kw):
        return (json.dumps(kw, separators=(",", ":")) + "\n").encode()
    for d in sorted(READINESS_STAGES) + [f"fixtureInitialMissing_{i}" for i in range(1, 16)]:
        r = encode(disposition=d, internalPaint=False, samples=[])
        prior.require(interpret(70, r) == ("captureGate", d, None))
    for d in ("fixtureInitialMissing_0", "fixtureInitialMissing_16", "fixtureInitialMissing_01",
              "unknownStage", "fixtureInitialMissing_14\n"):
        try:
            interpret(70, encode(disposition=d, internalPaint=False, samples=[]))
        except ValueError:
            continue
        raise AssertionError("unknown fixture stage accepted")
    for r in (encode(disposition="fixtureNativeWindow",internalPaint=True,samples=[]),
              encode(disposition="fixtureNativeWindow",internalPaint=False,samples=[{}]),
              encode(disposition="fixtureNativeWindow",internalPaint=False,samples=[], extra=0)):
        try:
            interpret(70, r)
        except ValueError:
            continue
        raise AssertionError("non-scalar receipt accepted")
    try:
        interpret(0, encode(disposition="fixtureNativeWindow",internalPaint=False,samples=[]))
    except ValueError:
        pass
    else:
        raise AssertionError("exit zero turned a failed gate into success")
    prior.require(interpret(74, b"") == ("captureGate", "childDeadline", None))
    previous = encode(disposition="fixtureUnavailable",internalPaint=False,samples=[])
    prior.require(interpret(70, previous) == ("captureGate", "fixtureUnavailable", None))
    valid = fixture()
    prior.require(interpret(0, encode(**valid)) == ("pixels", "guest_capture_style_sensitive", valid))
    # These are ordinary inert direct child processes; no GUI process is run.
    ok, wire = run_exact_child([sys.executable, "-B", "-c", "print('exact child')"], dict(os.environ))
    prior.require((ok, wire) == (0, b"exact child\n"))
    for statement, error, budget in [
        ("import time; time.sleep(5)", TimeoutError, 0.3),
        ("print('x'*8192)", ValueError, 3.0),
    ]:
        try:
            run_exact_child([sys.executable, "-B", "-c", statement], dict(os.environ), deadline_seconds=budget)
        except error:
            continue
        raise AssertionError("unqualified direct child accepted")
    print(f"{len(READINESS_STAGES) + 27} receipt controls and 3 direct child controls passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--offline-self-test"]:
        offline()
    elif sys.argv[1:] == ["--hosted-once"]:
        sys.exit(hosted())
    else:
        sys.exit(64)
