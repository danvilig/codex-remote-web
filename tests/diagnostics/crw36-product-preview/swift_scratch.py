"""Scoped scratch for the unchanged stock scripts' actual `swift -e` calls."""
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile

APPLE_SWIFT="/usr/bin/swift"
SCRIPT_PREFIX=b'#sourceLocation(file: "-e", line: 1)\n'
H64=re.compile(r"[a-f0-9]{64}\Z")
LIMIT=32768

class ScratchRefused(ValueError): pass

def require(condition):
    if not condition:raise ScratchRefused("unverified private Swift scratch")

def owned_dir(path,dev):
    s=path.lstat()
    require(stat.S_ISDIR(s.st_mode) and s.st_uid==os.getuid() and s.st_dev==dev and
            (s.st_mode&0o077)==0 and not os.path.ismount(path))
    return s.st_ino

def private_file(path,dev,maxbytes):
    flags=os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK
    fd=os.open(path,flags)
    with os.fdopen(fd,"rb") as f:
        s=os.fstat(f.fileno())
        require(stat.S_ISREG(s.st_mode) and s.st_uid==os.getuid() and s.st_dev==dev and s.st_nlink==1 and
                (s.st_mode&0o022)==0 and 0<=s.st_size<=maxbytes and path.lstat().st_ino==s.st_ino)
        blob=f.read(maxbytes+1)
        require(len(blob)==s.st_size)
    return blob,s.st_ino

def configure(scope,checkout,env):
    original=env["PATH"]
    require(shutil.which("swift",path=original)==APPLE_SWIFT)
    calls=scope/"swift-calls";calls.mkdir(mode=0o700)
    shimdir=scope/"stock-swift-path";shimdir.mkdir(mode=0o700)
    shim=shimdir/"swift"
    with shim.open("x") as f:
        f.write("#!/bin/sh\nexec /usr/bin/python3 -E -s -B "+shlex.quote(str(Path(__file__).resolve()))+' "$@"\n')
    shim.chmod(0o700)
    env|={"PATH":str(shimdir)+os.pathsep+original,"CRW36_SWIFT_ORIGINAL_PATH":original,
          "CRW36_SWIFT_CALLS":str(calls),"CRW36_SWIFT_CHECKOUT":str(checkout)}
    return calls

def invoke(calls,args,env):
    require(len(args)>=2 and args[0]=="-e")
    tree=SCRIPT_PREFIX+os.fsencode(args[1])+b"\n"
    require(0<len(tree)<=LIMIT)
    call=Path(tempfile.mkdtemp(prefix="call-",dir=calls))
    scratch=call/"scratch";scratch.mkdir(mode=0o700)
    child_env={**env,"TMPDIR":str(scratch)}
    # Foreground only. Receipt is written solely after waiting for the same
    # Apple Swift child, not on signal, timeout, or a failing tool exit.
    code=subprocess.run([APPLE_SWIFT,*args],env=child_env,check=False).returncode
    if code==0:
        fd=os.open(call/"waited.json",os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
        with os.fdopen(fd,"w") as f:json.dump({"exit":0,"bytes":len(tree),"source":sha256(tree).hexdigest()},f)
    return code if code>=0 else 128-code

def plan_cleanup(calls,scope):
    require(calls.parent==scope and calls.name=="swift-calls" and scope.resolve()==scope)
    dev=scope.lstat().st_dev
    owned_dir(scope,dev)
    files=[]; dirs=[]
    def directory(path):
        ino=owned_dir(path,dev)
        return sorted(path.iterdir()),ino
    children,calls_ino=directory(calls)
    require(1<=len(children)<=24)
    for call in children:
        require(re.fullmatch(r"call-[a-z0-9_]{8}",call.name) is not None)
        parts,call_ino=directory(call)
        require([x.name for x in parts]==["scratch","waited.json"])
        receipt,receipt_ino=private_file(call/"waited.json",dev,180)
        row=json.loads(receipt)
        require(isinstance(row,dict) and set(row)=={"exit","bytes","source"} and type(row["exit"]) is int and row["exit"]==0 and
                type(row["bytes"]) is int and 0<row["bytes"]<=LIMIT and isinstance(row["source"],str) and H64.fullmatch(row["source"]))
        scratch,scratch_ino=directory(call/"scratch")
        require(len(scratch)<=2)
        seen=set()
        for folder in scratch:
            require(re.fullmatch(r"TemporaryDirectory\.[A-Za-z0-9]{6}",folder.name) is not None)
            items,folder_ino=directory(folder)
            require(len(items)<=1)
            for f in items:
                require(f.name in {"main.swift",".keep-directory"} and f.name not in seen)
                seen.add(f.name)
                data,ino=private_file(f,dev,LIMIT)
                require((f.name==".keep-directory" and data==b"") or
                        (f.name=="main.swift" and len(data)==row["bytes"] and sha256(data).hexdigest()==row["source"]))
                files.append((f,ino))
            dirs.append((folder,folder_ino))
        files.append((call/"waited.json",receipt_ino))
        dirs.extend([(call/"scratch",scratch_ino),(call,call_ino)])
    dirs.append((calls,calls_ino))
    return dev,files,dirs

def remove_known(plan):
    dev,files,dirs=plan
    for path,ino in files:
        s=path.lstat()
        require(stat.S_ISREG(s.st_mode) and s.st_ino==ino and s.st_dev==dev and s.st_uid==os.getuid() and s.st_nlink==1)
        path.unlink()
    for path,ino in dirs:
        require(owned_dir(path,dev)==ino)
        path.rmdir()
    require(all(not os.path.lexists(path) for path,_ in files+dirs))

def shell():
    env=dict(os.environ)
    caller=Path(env.pop("CRW36_SWIFT_CHECKOUT")).resolve()
    calls=Path(env.pop("CRW36_SWIFT_CALLS"))
    env["PATH"]=env.pop("CRW36_SWIFT_ORIGINAL_PATH")
    require(sys.platform=="darwin" and env.get("GITHUB_ACTIONS")=="true" and env.get("RUNNER_ENVIRONMENT")=="github-hosted" and
            env.get("GITHUB_REPOSITORY_ID")=="1442411350" and caller==Path.cwd().resolve() and
            calls.parent.parent==Path(env["RUNNER_TEMP"]).resolve() and calls.name=="swift-calls")
    dev=calls.parent.lstat().st_dev
    owned_dir(calls.parent,dev)
    owned_dir(calls,dev)
    if sys.argv[1:2]!=["-e"]:
        os.execve(APPLE_SWIFT,[APPLE_SWIFT,*sys.argv[1:]],env)
    return invoke(calls,sys.argv[1:],env)

if __name__=="__main__":
    try:raise SystemExit(shell())
    except (OSError,ValueError,TypeError,KeyError,subprocess.SubprocessError):
        # It runs behind the existing private stock pipe; still no paths or source.
        raise SystemExit(64)
