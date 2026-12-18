"""One standard LaunchServices diagnostic; all prior fixtures remain read-only."""
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(HERE.parent / "crw36-display-style"))
import run_pair as prior
sys.path.insert(0, str(HERE.parent / "crw36-display-ready"))
import run_ready as readiness

BASE = "3e790d34faa9c4f3d811e4d92188e5635d850b9d"
BASE_TREE = "c0c3ac302ddae7f2157513abc73e94b57c53f04c"
REF = "refs/heads/codex/crw36-owned-display-launch"
YAML = ".github/workflows/crw36-owned-display-launch.yml"
PKG = "tests/diagnostics/crw36-display-launch/"
EXPECTED = prior.EXPECTED | dict(GITHUB_REF=REF, GITHUB_WORKFLOW_REF=f"{prior.REPO}/{YAML}@{REF}",
                                 GITHUB_JOB="owned_display_launch_once")
ALLOWED = {YAML, *(PKG + f for f in ("LaunchMain.swift", "OwnedFixture.swift", "run_launch.py"))}
LAUNCH_FAILURES = {"runtimeUnavailable", "consoleUnavailable", "captureAccessUnavailable",
                   "launchCallbackUnavailable", "launchRejected", "launchIdentityMismatch",
                   "ownedLaunchForceStopped", "ownedTerminationUnconfirmed", "ownedLaunchNoReceipt", "launcherLoopReturned"}
EARLY_CHILD_FAILURES = {"runtimeUnavailable", "consoleUnavailable", "captureAccessUnavailable",
                        "launchAttestationMissing", "fixtureAppLoopReturned"}
LIB = tuple(prior.OLD / (name + ".swift") for name in prior.LIB if name != "OwnedFixture") + (
    HERE / "OwnedFixture.swift", HERE / "LaunchMain.swift", prior.HERE / "OwnDisplayABA.swift",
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
    if rc == 74 and not data:
        return "launcherDeadline", None, None
    prior.require(data.endswith(b"\n") and data.count(b"\n") == 1)
    report = json.loads(data)
    prior.require(type(report) is dict and report.keys() == {"launch", "app"})
    state = report["launch"]
    prior.require(type(state) is str)
    if state != "ownedLaunchExited":
        prior.require(rc == 70 and state in LAUNCH_FAILURES and report["app"] is None)
        return state, None, None
    app = report["app"]
    prior.require(type(app) is dict and app.keys() == {"pid", "initialPolicy", "fixture"}
                  and type(app["pid"]) is int and 1 < app["pid"] < 2**31)
    policy = app["initialPolicy"]
    prior.require(policy in ("notObserved", "regular", "accessory", "prohibited", "unknown"))
    receipt = app["fixture"]
    if policy != "regular":
        prior.require(type(receipt) is dict and receipt.keys() == {"disposition", "internalPaint", "samples"}
                      and rc == 70 and receipt["internalPaint"] is False and receipt["samples"] == [])
        reason = receipt["disposition"]
        options = EARLY_CHILD_FAILURES if policy == "notObserved" else {"initialPolicyNotRegular"}
        prior.require(type(reason) is str and reason in options)
        return state, policy, ("captureGate", reason, None)
    stage, outcome, evidence = readiness.interpret(rc, (json.dumps(receipt) + "\n").encode())
    return state, policy, (stage, outcome, evidence)


def hosted():
    try:
        child_env = admit(os.environ)
    except (KeyError, OSError, TypeError, ValueError, sp.SubprocessError):
        prior.report("admission", "refused")
        return 64
    with tempfile.TemporaryDirectory(prefix="crw36-display-ready-") as tmp:
        td = Path(tmp)
        env = prior.clipped_env(td)
        try:
            binary, sdk = build(td, env)
        except (OSError, ValueError, sp.SubprocessError):
            prior.report("compile", "failedOrTimedOut")
            return 65
        prior.report("compile", "appleSDKBuiltAndAdHocVerified", sdk=sdk)
        try:
            rc, data = prior.bounded([str(binary), "--hosted-display-launchservices"], env | child_env)
            launch, policy, result = interpret(rc, data)
        except (TimeoutError, sp.TimeoutExpired):
            prior.report("captureGate", "wrapperDeadline")
            return 70
        except (OSError, ValueError, TypeError):
            prior.report("captureGate", "invalidOrUnavailableReceipt")
            return 70
        prior.report("launch", launch)
        if policy is not None:
            prior.report("initialPolicy", policy)
        if result is None:
            return 70
        stage, outcome, evidence = result
        prior.report(stage, outcome, **({"evidence": evidence} if evidence is not None else {}))
        return 0 if evidence is not None else 70


def offline():
    from verify_pair import fixture
    def encode(x):
        return (json.dumps(x) + "\n").encode()
    def child(policy, result):
        return encode(dict(launch="ownedLaunchExited", app=dict(pid=321, initialPolicy=policy, fixture=result)))
    def empty(d):
        return dict(disposition=d, internalPaint=False, samples=[])
    good = fixture()
    for label in LAUNCH_FAILURES:
        prior.require(interpret(70, encode(dict(launch=label, app=None))) == (label, None, None))
    prior.require(interpret(74,b"") == ("launcherDeadline", None, None))
    for d in EARLY_CHILD_FAILURES:
        prior.require(interpret(70, child("notObserved", empty(d))) ==
                      ("ownedLaunchExited", "notObserved", ("captureGate", d, None)))
    for policy in ("accessory","prohibited","unknown"):
        prior.require(interpret(70, child(policy, empty("initialPolicyNotRegular"))) ==
                      ("ownedLaunchExited", policy, ("captureGate", "initialPolicyNotRegular", None)))
    prior.require(interpret(70, child("regular", empty("fixtureInitialMissing_3"))) ==
                  ("ownedLaunchExited", "regular", ("captureGate", "fixtureInitialMissing_3", None)))
    prior.require(interpret(0, child("regular", good)) ==
                  ("ownedLaunchExited", "regular", ("pixels", "guest_capture_style_sensitive", good)))
    bad = [(0, child("regular", empty("fixtureNativeWindow"))),
           (0, child("accessory", good)), (70, child("prohibited", empty("captureAccessUnavailable"))),
           (70, child("bogus", empty("fixtureActivationPolicy"))), (70, child("notObserved", empty("fixtureMetalSetup"))),
           (70, encode(dict(launch="ownedLaunchExited",app=dict(pid=True,initialPolicy="regular",fixture=good)))),
           (70, encode(dict(launch="launchRejected",app=dict(pid=3)))),
           (70, encode(dict(launch="launchRejected"))),  # synthesized Optional omission, not our wire format
           (0, encode(dict(launch="ownedLaunchExited",app=None))),
           (70, encode(dict(launch="unknown",app=None))), (70, b"{}\n{}\n")]
    for rc, data in bad:
        try:
            interpret(rc, data)
        except (TypeError, ValueError):
            continue
        raise AssertionError("invalid launch/fixture receipt accepted")
    print(f"{len(LAUNCH_FAILURES)+len(EARLY_CHILD_FAILURES)+6+len(bad)} launch/identity/policy receipt controls passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--offline-self-test"]:
        offline()
    elif sys.argv[1:] == ["--hosted-once"]:
        sys.exit(hosted())
    else:
        sys.exit(64)
