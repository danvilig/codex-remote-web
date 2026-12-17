#!/bin/bash
# CRW #36: exact own-window outer AppKit host comparator for old 26A434 only.
set -euo pipefail
umask 077
export LC_ALL=C

# Pure positional predicate. A test PASS is not a runnable GUI admission.
admit() {
    [[ $# == 9 && "$1" == true && "$2" == github-hosted &&
       "$3" == danvilig/codex-remote-web && "$4" == refs/heads/codex/macos27-outer-host-26a434 &&
       "$5" == push && "$6" == 1 && "$7" == Darwin && "$8" == arm64 && "$9" == 26A434 ]]
}
if [[ $# == 1 && "$1" == --test-policy ]]; then
    expected=(true github-hosted danvilig/codex-remote-web refs/heads/codex/macos27-outer-host-26a434 push 1 Darwin arm64 26A434)
    admit "${expected[@]}"
    n=1
    wrong=(false self-hosted another-org/another-repo refs/heads/develop pull_request 2 Linux x86_64 26B131)
    for ix in "${!wrong[@]}"; do
        denied=("${expected[@]}")
        denied[$ix]="${wrong[$ix]}"
        if admit "${denied[@]}"; then printf 'FAIL policy field %s\n' "$ix" >&2; exit 1; fi
        n=$((n + 1))
    done
    if admit "${expected[@]:0:8}" || admit "${expected[@]}" extra; then exit 1; fi
    n=$((n + 2))
    printf 'PASS %s admission controls; no GUI or capture attempted\n' "$n"
    exit
fi
if [[ $# != 1 || "$1" != --ci-outer-host ]]; then
    echo 'usage: --test-policy, or --ci-outer-host (exact standard GitHub-hosted 26A434 branch only)' >&2
    exit 64
fi
osbuild=$(/usr/bin/sw_vers -buildVersion)
kernel=$(/usr/bin/uname -s)
arch=$(/usr/bin/uname -m)
if ! admit "${GITHUB_ACTIONS:-}" "${RUNNER_ENVIRONMENT:-}" "${GITHUB_REPOSITORY:-}" \
             "${GITHUB_REF:-}" "${GITHUB_EVENT_NAME:-}" "${GITHUB_RUN_ATTEMPT:-}" "$kernel" "$arch" "$osbuild"; then
    printf 'UNTESTED_OLD_LINEAGE: expected hosted ARM64 26A434; actual %s/%s/%s. No fixture launched.\n' "$kernel" "$arch" "$osbuild" >&2
    exit 78
fi

script_dir=$(cd "$(dirname "$0")" && pwd -P)
observed_main=$(/usr/bin/shasum -a 256 "$script_dir/main.swift" | /usr/bin/awk '{print $1}')
observed_adapter=$(/usr/bin/shasum -a 256 "$script_dir/OwnedLaunch.swift" | /usr/bin/awk '{print $1}')
observed_outer=$(/usr/bin/shasum -a 256 "$script_dir/OuterLayer.swift" | /usr/bin/awk '{print $1}')
observed_plist=$(/usr/bin/shasum -a 256 "$script_dir/Info.plist" | /usr/bin/awk '{print $1}')
if [[ "$observed_main" != dda7ff57395df6c42f7860120ca10e6462b85a99e974d09f828631629920c086 ||
      "$observed_adapter" != 7c1b2dbf8a011f8125696a69224ac66cf3527f7ca7849a6539a1eb7f16601285 ||
      "$observed_outer" != 65fb9911c492f4a0ca8ff85869606813a39ba678e75169681916d5fa0a83154a ||
      "$observed_plist" != e2e2c004f182bf68eaeb5c501372b3d7fa1bd99ae08b6d8761c80994d83418ba ]]; then
    echo 'STOP: pinned Swift comparator source or application metadata did not match.' >&2
    exit 78
fi
work=$(mktemp -d "${RUNNER_TEMP:?}/crw-outer-host-build.XXXXXXXX")
work=$(cd "$work" && pwd -P)
evidence="$RUNNER_TEMP/crw-26a434-outer-host-evidence"
cleanup() {
    if [[ -x "$work/ls-control" && -f "$evidence/fixture-launch.json" ]]; then
        "$work/ls-control" --stop-owned "$evidence" 2>/dev/null || true
    fi
    # Only delete the unique build directory we created in this job.
    /bin/rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -- "$evidence"
evidence=$(cd "$evidence" && pwd -P)
{
    printf 'arm=OLD_26A434_OUTER_HOST_HYPOTHESIS_ONLY\n'
    printf 'main_sha256=%s adapter_sha256=%s outer_sha256=%s plist_sha256=%s\n' "$observed_main" "$observed_adapter" "$observed_outer" "$observed_plist"
    printf 'unchanged_capture_pair_source_sha256=%s\n' 'db6f0da8d2f23f8359c71c07ed50c8fd4a5f4c8ae5dd2d2e7872bd424f3db771'
    printf 'head_sha=%s run_id=%s attempt=%s image_os=%s image_version=%s\n' \
      "${GITHUB_SHA:-unknown}" "${GITHUB_RUN_ID:-unknown}" "${GITHUB_RUN_ATTEMPT:-unknown}" \
      "${ImageOS:-unknown}" "${ImageVersion:-unknown}"
    /usr/bin/sw_vers
    /usr/bin/xcrun swiftc --version
    /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' /Applications/Safari.app/Contents/Info.plist || true
} >"$evidence/fixture-runtime.txt"
/usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos15 \
    -module-cache-path "$work/cache" "$script_dir/main.swift" "$script_dir/OwnedLaunch.swift" "$script_dir/OuterLayer.swift" \
    -o "$work/ls-control"
"$work/ls-control" --self-test | tee "$evidence/fixture-self-test.txt"
# Must hold BEFORE even building/signing and launching the disposable .app.
"$work/ls-control" --preflight 2>&1 | tee "$evidence/fixture-preflight.txt"
bundle="$work/CRW-Outer-Host-Control.app"
mkdir -p -- "$bundle/Contents/MacOS"
cp "$work/ls-control" "$bundle/Contents/MacOS/CRWFocusControl"
cp "$script_dir/Info.plist" "$bundle/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$bundle" >"$evidence/fixture-sign.txt" 2>&1
/usr/bin/codesign --verify --strict "$bundle" >>"$evidence/fixture-sign.txt" 2>&1
"$work/ls-control" --launch-inactive "$bundle" "$evidence" 2>&1 | tee "$evidence/fixture-launch-log.txt"
"$work/ls-control" --capture "$evidence" 2>&1 | tee "$evidence/fixture-capture.txt"
