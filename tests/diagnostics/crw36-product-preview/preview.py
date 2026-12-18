"""No-upload standard macOS 27 product preview; never a Mac15-built release gate."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import swift_scratch

BASE="afbcbc7cf1edc7c091a73715b45349681216f7da"
REF="refs/heads/codex/crw36-product-direct-root-once"
REPO="danvilig/codex-remote-web"
ROOT=Path(__file__).resolve().parents[3]
HASH=r"[a-f0-9]{64}"
STOCK={
 "scripts/package-platform.ts":"419b10792b76488cc27e285bbb970c2ba174e9ede9a89a9757175f2c9220c300",
 "scripts/installer.ts":"7f5480dde79fc313dee4f6ef163d40eb18e202230b67d2ab3aa43d4b729fc03b",
 "scripts/standalone.ts":"4f2a2c38af286247f8889014341b659da6f327a98c3b1127a44d88619bdc8a4c",
 "scripts/macos-dmg.ts":"472093629cdea77fa5ba5123287e8700e897f7c15f2f456a4319176746049d73",
 "tests/browser/installer.e2e.mjs":"2ed4637821a9ab573fa17d9aefc534a0c9ede26652806479c6748bb0d3674eaa",
 "tests/browser/macos-native.e2e.mjs":"66e6b3132140d35a8ac7a0f8f4be1541f172fab3af5e9b1e049e9fd427e3f874",
 "tests/helpers/macos-native-driver.m":"b83b8e8372964027d0adb75286b1f8f015fda4cfe713c4516a28610f8f8f499a",
 "scripts/macos-validation.ts":"7442cadae441eaa7ab8f25e57fc206083255578fb2bcb691305b33f486fb9c4a",
}
PKG="codex-remote-web-0.2.1-beta.1-macos-arm64"
LIMITS=(OSError,ValueError,KeyError,AttributeError,TypeError,subprocess.SubprocessError)

def need(x):
    if not x:raise ValueError("controlled preview refused")

def check_context(e,event):
    head=e.get("GITHUB_SHA","")
    need(re.fullmatch(r"[a-f0-9]{40}",head) is not None and head!=BASE and
         head==e.get("GITHUB_WORKFLOW_SHA")==e.get("CRW36_PRODUCT_DIRECT_ROOT_APPROVED_HEAD"))
    flow=f"{REPO}/.github/workflows/crw36-product-preview.yml@{REF}"
    expected={"GITHUB_ACTIONS":"true","RUNNER_ENVIRONMENT":"github-hosted","RUNNER_OS":"macOS","RUNNER_ARCH":"ARM64",
      "GITHUB_REPOSITORY":REPO,"GITHUB_REPOSITORY_ID":"1442411350","GITHUB_ACTOR":"danvilig","GITHUB_ACTOR_ID":"230506945",
      "GITHUB_TRIGGERING_ACTOR":"danvilig","GITHUB_REF":REF,"GITHUB_WORKFLOW_REF":flow,"GITHUB_RUN_ATTEMPT":"1",
      "GITHUB_JOB":"product_dmg_preview_once","GITHUB_EVENT_NAME":"push"}
    need(all(e.get(k)==v for k,v in expected.items()) and
         re.fullmatch(r"[0-9]{8}\.[0-9]+\.[0-9]+",e.get("ImageVersion","")) is not None)
    need(event.get("ref")==REF and event.get("after")==head and event.get("before")=="0"*40 and
         event.get("created") is True and event.get("forced") is False and event.get("deleted") is False and
         event.get("repository",{}).get("id")==1442411350 and event.get("sender",{}).get("id")==230506945)
    return head

def digest(file,limit=128_000_000):
    with file.open("rb") as f:
        s=os.fstat(f.fileno())
        need(stat.S_ISREG(s.st_mode) and not file.is_symlink() and 0<s.st_size<=limit)
        h=hashlib.sha256()
        for b in iter(lambda:f.read(262144),b""):h.update(b)
        need(f.tell()==s.st_size)
    return h.hexdigest()

def sealed(file):
    actual=digest(file)
    side=file.with_name(file.name+".sha256")
    need(side.stat().st_size<=192 and side.read_text()==f"{actual}  {file.name}\n")
    return actual

def classify(check,lifecycle,code,guest,head,dmgh,portableh,inner42):
    system=check["system"]
    c=check["checks"]
    need(re.fullmatch(HASH,dmgh) and re.fullmatch(HASH,portableh) and check["sourceCommit"]==head and
         check["installer"]==PKG+".dmg" and check["sha256"]==dmgh and system["major"]==system["expectedMajor"]==27 and
         all(system[k]==guest[k] for k in ("version","build","arch")))
    need(c["dmgIntegrityAndMount"] is True and c["relocatedApplicationAndRuntimeSignatures"] is True and
         bool(c["finderLayoutAndBackground"]) and c["installedGatewayAndPty"] is True and c["minimumSystemVersion"]=="15.0")
    need(all(lifecycle.get(k) is True for k in ("closeAndMinimizeReopen","quitWithGatewayContinuity","relaunchAndCleanUninstall")))
    counts=(lifecycle["sidebarInkPixels"],lifecycle["reopenedSidebarInkPixels"]["close"],lifecycle["reopenedSidebarInkPixels"]["minimize"])
    need(all(type(n) is int and 0<=n<=151200 for n in counts))
    if code==0 and all(n>100 for n in counts) and check["status"]=="passed" and c.get("installedDesktopLaunchUiAndLifecycle") is True:
        result="mac27_built_candidate_passed_stock_installer"
    elif code==1 and inner42 and any(n<=100 for n in counts) and check["status"]=="failed" and check.get("failureCode")=="MACOS_VISIBLE_COMPOSITE" and c.get("installedDesktopLaunchAndLifecycle") is True:
        result="mac27_built_candidate_visible_composite_failed"
    else:raise ValueError("stock installer not qualified")
    return {"state":result,"officialMac15BuiltAcceptance":False,"buildGuest":guest,"validationGuest":guest,
      "sourceCommit":head,"dmg":dmgh,"portable":portableh,"sidebarPixels":{"initial":counts[0],"reopen":counts[1],"restore":counts[2]},
      "stockLifecyclePassed":True}

def private_tree(path,dev):
    # Never follow a link or recursively remove a mounted foreign tree.
    todo=[path];count=0
    while todo:
        entry=todo.pop(); info=entry.lstat();count+=1
        need(count<=4096 and info.st_dev==dev and info.st_uid==os.getuid())
        if stat.S_ISDIR(info.st_mode):
            need(not os.path.ismount(entry))
            with os.scandir(entry) as rows:
                for row in rows:
                    need(len(todo)<4096)
                    todo.append(Path(row.path))
        else:need(stat.S_ISREG(info.st_mode) and info.st_nlink==1)
    need(stat.S_ISDIR(path.lstat().st_mode))

def run(progress=None):
    def at(value):
        if progress is not None:progress[:] = [value]
    at("host_and_owner")
    os.umask(0o077)
    e=dict(os.environ)
    need(sys.platform=="darwin" and e.get("GITHUB_ACTIONS")=="true")
    event=Path(e["GITHUB_EVENT_PATH"])
    need(0<event.stat().st_size<=262144)
    head=check_context(e,json.loads(event.read_bytes()))
    def capture(*args):
        return subprocess.check_output(args,cwd=ROOT,stderr=subprocess.DEVNULL,text=True,timeout=12).strip()
    at("checkout_and_stock_files")
    need(ROOT==Path(e["GITHUB_WORKSPACE"]).resolve() and capture("/usr/bin/git","rev-parse","HEAD")==head and
         capture("/usr/bin/git","rev-parse","HEAD^")==BASE and not capture("/usr/bin/git","status","--porcelain"))
    guest={"version":capture("/usr/bin/sw_vers","-productVersion"),"build":capture("/usr/bin/sw_vers","-buildVersion"),
      "arch":capture("/usr/bin/uname","-m"),"image":e["ImageVersion"]}
    need(guest["version"].split(".")[0]=="27" and re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?",guest["version"]) and
         re.fullmatch(r"[0-9]{2}[A-Z][0-9A-Za-z]{1,12}",guest["build"]) and guest["arch"]=="arm64")
    need(all(digest(ROOT/file)==value for file,value in STOCK.items()))
    at("toolchain_and_headers")
    tools=("node","npm","bun","go","xcrun","hdiutil","tiffutil","ditto","osascript","codesign","screencapture","swift")
    need(all(shutil.which(t) for t in tools))
    node=Path(shutil.which("node")).resolve()
    headers=node.parents[1]
    need((headers/"include/node/node.h").is_file() and capture(str(node),"-v")=="v"+(ROOT/".node-version").read_text().strip() and
         capture("bun","--version")== (ROOT/".bun-version").read_text().strip())
    need(capture("go","env","GOVERSION")=="go1.27.3")
    at("private_stage")
    artifacts=ROOT/".artifacts"
    need(not artifacts.exists() and not artifacts.is_symlink())
    ROOT.chmod(0o700)
    scope=Path(tempfile.mkdtemp(prefix="crw36-product-preview-",dir=e["RUNNER_TEMP"])).resolve()
    prep=scope/"prep-temp";prep.mkdir(mode=0o700)
    temp=scope/"test-temp";temp.mkdir(mode=0o700)
    allowed={"PATH","HOME","USER","LOGNAME","LANG","LC_ALL","CI","GOMODCACHE","GOPATH","SSL_CERT_FILE","DEVELOPER_DIR","SDKROOT","RUNNER_TEMP"}
    env={k:v for k,v in e.items() if k in allowed}
    env|={"TARGET_OS":"darwin","TARGET_ARCH":"arm64","CODEX_WEBUI_EXPECT_MACOS_MAJOR":"27","CODEX_WEBUI_EXPECT_NATIVE_GATEWAY":"1",
      "TMPDIR":str(prep),"npm_config_nodedir":str(headers)}
    def private(argv,name,seconds):
        with (scope/name).open("xb") as f:
            return subprocess.run(argv,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=seconds,check=False).returncode
    at("dependencies_and_ordering_test")
    need(private(["bun","install","--frozen-lockfile"],"dependencies.private",240)==0)
    need(private(["npm","rebuild","node-pty"],"node-pty.private",240)==0)
    need(private([str(node),"--test","tests/unit/macos-window-direct-root.test.mjs"],"ordering.private",60)==0)
    env["TMPDIR"]=str(temp)
    # Only the exact stock `swift -e` subprocesses use this partition.
    at("swift_custody_setup")
    env|={k:e[k] for k in ("GITHUB_ACTIONS","RUNNER_ENVIRONMENT","GITHUB_REPOSITORY_ID")}
    calls=swift_scratch.configure(scope,ROOT,env)
    # This exact stock entry builds, tests the portable, builds the DMG,
    # then runs installer.e2e (which includes the unchanged native E2E).
    at("stock_build_and_install")
    code=private(["bun","scripts/package-platform.ts"],"stock.private",1400)
    def readsmall(f,limit=262144):
        need(f.stat().st_size<=limit and not f.is_symlink())
        return f.read_text()
    build=artifacts/"release"
    at("stock_installation_receipts" if (artifacts/"release"/(PKG+".dmg")).exists() else "stock_package_unavailable")
    out=classify(json.loads(readsmall(artifacts/"macos-installation-check.json")),
      json.loads(readsmall(artifacts/"macos-desktop-lifecycle.json")),code,guest,head,
      sealed(build/(PKG+".dmg")),sealed(build/(PKG+".tar.gz")),
      "node failed (42):" in readsmall(scope/"stock.private",4_000_000) if code==1 else False)
    # Scope is private even on an early failure. Successful stock lifecycle
    # is not an independent census of every Apple/helper process.
    at("unexpected_test_scratch")
    swift_scratch.owned_dir(temp,scope.lstat().st_dev)
    need(not any(temp.iterdir()))
    at("unverified_swift_scratch")
    plan=swift_scratch.plan_cleanup(calls,scope)
    at("swift_scratch_delete")
    swift_scratch.remove_known(plan)
    at("artifact_tree_unverified")
    private_tree(artifacts,ROOT.lstat().st_dev)
    at("private_tree_unverified")
    dev=Path(e["RUNNER_TEMP"]).resolve().lstat().st_dev
    swift_scratch.owned_dir(scope,dev)
    private_tree(scope,dev)
    at("artifact_delete")
    shutil.rmtree(artifacts)
    at("private_scope_delete")
    shutil.rmtree(scope)
    at("cleanup_readback")
    need(not os.path.lexists(artifacts) and not os.path.lexists(scope))
    print(json.dumps(out,separators=(",",":")),flush=True)
    return 0 if code==0 else 42

if __name__=="__main__":
    progress=["host_and_owner"]
    try:raise SystemExit(run(progress))
    except LIMITS:
        print(json.dumps({"state":"mac27_built_candidate_unqualified","officialMac15BuiltAcceptance":False,
                         "gate":progress[0]},separators=(",",":")),flush=True)
        raise SystemExit(64)
