#!/bin/bash
# CRW #36: synthetic same-window 26A434 failure-lineage comparator only.
set -euo pipefail
umask 077
export LC_ALL=C

# Pure positional predicate. A test PASS is not a runnable GUI admission.
admit() {
    [[ $# == 9 && "$1" == true && "$2" == github-hosted &&
       "$3" == danvilig/codex-remote-web && "$4" == refs/heads/codex/macos27-focus-lineage-26a434 &&
       "$5" == push && "$6" == 1 && "$7" == Darwin && "$8" == arm64 && "$9" == 26A434 ]]
}
if [[ $# == 1 && "$1" == --test-policy ]]; then
    expected=(true github-hosted danvilig/codex-remote-web refs/heads/codex/macos27-focus-lineage-26a434 push 1 Darwin arm64 26A434)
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
if [[ $# != 1 || "$1" != --ci-focus-lineage ]]; then
    echo 'usage: --test-policy, or --ci-focus-lineage (exact standard GitHub-hosted 26A434 branch only)' >&2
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
expected_source=065a83ed6ca4d4612af68c16b10eab8adb130b6af55b34e5858679052703d8ce
observed_source=$(/usr/bin/shasum -a 256 "$script_dir/macos-focus-control.swift" | /usr/bin/awk '{print $1}')
if [[ "$observed_source" != "$expected_source" ]]; then
    echo 'UNTESTED_OLD_LINEAGE: pinned Swift comparator source did not match.' >&2
    exit 78
fi
work=$(mktemp -d "${RUNNER_TEMP:?}/crw-focus-build.XXXXXXXX")
fixture_pid=''
cleanup() {
    if [[ -n "$fixture_pid" ]]; then kill "$fixture_pid" 2>/dev/null || true; wait "$fixture_pid" 2>/dev/null || true; fi
    # Only delete the unique build scratch we created above.
    /bin/rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# Fixed fresh evidence path for the restricted upload. Never read old evidence.
evidence="$RUNNER_TEMP/crw-26a434-focus-evidence"
mkdir -- "$evidence"
{
    printf 'arm=OLD_26A434_FOCUS_HYPOTHESIS_ONLY\n'
    printf 'source_sha256=%s\n' "$observed_source"
    printf 'head_sha=%s run_id=%s attempt=%s image_os=%s image_version=%s\n' \
      "${GITHUB_SHA:-unknown}" "${GITHUB_RUN_ID:-unknown}" "${GITHUB_RUN_ATTEMPT:-unknown}" \
      "${ImageOS:-unknown}" "${ImageVersion:-unknown}"
    /usr/bin/sw_vers
    /usr/bin/xcrun swiftc --version
    /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' /Applications/Safari.app/Contents/Info.plist || true
} >"$evidence/fixture-runtime.txt"
/usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos15 \
    -module-cache-path "$work/cache" "$script_dir/macos-focus-control.swift" -o "$work/layer-control"
"$work/layer-control" --self-test | tee "$evidence/fixture-self-test.txt"
"$work/layer-control" --preflight 2>&1 | tee "$evidence/fixture-preflight.txt"
"$work/layer-control" --serve "$evidence" >"$evidence/fixture-host.txt" 2>&1 &
fixture_pid=$!
"$work/layer-control" --capture "$evidence" "$fixture_pid" 2>&1 | tee "$evidence/fixture-capture.txt"
