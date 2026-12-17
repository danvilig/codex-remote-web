#!/bin/bash
# CRW #36: ordinary same-process LaunchServices comparator for old 26A434 only.
set -euo pipefail
umask 077
export LC_ALL=C

# Pure positional predicate. A test PASS is not a runnable GUI admission.
admit() {
    [[ $# == 9 && "$1" == true && "$2" == github-hosted &&
       "$3" == danvilig/codex-remote-web && "$4" == refs/heads/codex/macos27-launchservices-lineage-26a434 &&
       "$5" == push && "$6" == 1 && "$7" == Darwin && "$8" == arm64 && "$9" == 26A434 ]]
}
if [[ $# == 1 && "$1" == --test-policy ]]; then
    expected=(true github-hosted danvilig/codex-remote-web refs/heads/codex/macos27-launchservices-lineage-26a434 push 1 Darwin arm64 26A434)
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
if [[ $# != 1 || "$1" != --ci-launchservices-lineage ]]; then
    echo 'usage: --test-policy, or --ci-launchservices-lineage (exact standard GitHub-hosted 26A434 branch only)' >&2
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
observed_main=$(/usr/bin/shasum -a 256 "$script_dir/macos-ls-focus-control.swift" | /usr/bin/awk '{print $1}')
observed_adapter=$(/usr/bin/shasum -a 256 "$script_dir/LaunchServicesAdapter.swift" | /usr/bin/awk '{print $1}')
observed_plist=$(/usr/bin/shasum -a 256 "$script_dir/Info.plist" | /usr/bin/awk '{print $1}')
if [[ "$observed_main" != "0ca1cea6b22ef2a329f8aa2091c24f55a09f56576cb819190ea262b9f5310898" || "$observed_adapter" != "5cfd84d5b42a0f2e2423c1ad866e73785ac8738ec935c4758285b86193b7ba37" || "$observed_plist" != 1fe4db0b9189884c8c808d70a48fc6b6129c6e3698e7b9d7561a465a7d8130f0 ]]; then
    echo 'STOP: pinned Swift comparator source or application metadata did not match.' >&2
    exit 78
fi
work=$(mktemp -d "${RUNNER_TEMP:?}/crw-launchservices-build.XXXXXXXX")
work=$(cd "$work" && pwd -P)
evidence="$RUNNER_TEMP/crw-26a434-launchservices-evidence"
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
    printf 'arm=OLD_26A434_LAUNCHSERVICES_HYPOTHESIS_ONLY\n'
    printf 'main_sha256=%s adapter_sha256=%s plist_sha256=%s\n' "$observed_main" "$observed_adapter" "$observed_plist"
    printf 'unchanged_capture_pair_source_sha256=%s\n' 'db6f0da8d2f23f8359c71c07ed50c8fd4a5f4c8ae5dd2d2e7872bd424f3db771'
    printf 'head_sha=%s run_id=%s attempt=%s image_os=%s image_version=%s\n' \
      "${GITHUB_SHA:-unknown}" "${GITHUB_RUN_ID:-unknown}" "${GITHUB_RUN_ATTEMPT:-unknown}" \
      "${ImageOS:-unknown}" "${ImageVersion:-unknown}"
    /usr/bin/sw_vers
    /usr/bin/xcrun swiftc --version
    /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' /Applications/Safari.app/Contents/Info.plist || true
} >"$evidence/fixture-runtime.txt"
/usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos15 \
    -module-cache-path "$work/cache" "$script_dir/macos-ls-focus-control.swift" "$script_dir/LaunchServicesAdapter.swift" \
    -o "$work/ls-control"
"$work/ls-control" --self-test | tee "$evidence/fixture-self-test.txt"
# Must hold BEFORE even building/signing and launching the disposable .app.
"$work/ls-control" --preflight 2>&1 | tee "$evidence/fixture-preflight.txt"
bundle="$work/CRW-LaunchServices-Control.app"
mkdir -p -- "$bundle/Contents/MacOS"
cp "$work/ls-control" "$bundle/Contents/MacOS/CRWFocusControl"
cp "$script_dir/Info.plist" "$bundle/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$bundle" >"$evidence/fixture-sign.txt" 2>&1
/usr/bin/codesign --verify --strict "$bundle" >>"$evidence/fixture-sign.txt" 2>&1
"$work/ls-control" --launch-inactive "$bundle" "$evidence" 2>&1 | tee "$evidence/fixture-launch-log.txt"
"$work/ls-control" --capture "$evidence" 2>&1 | tee "$evidence/fixture-capture.txt"
