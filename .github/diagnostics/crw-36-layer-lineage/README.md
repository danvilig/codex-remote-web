# CRW #36: old 26A434 failure-lineage arm (no DMG)

This is intentionally not the changed-build acceptance arm, a product fix,
or a release check. The unchanged Swift fixture is the one delivered in
CRW-Issue-36-Three-Layer-CI-Control.zip (SHA-256 ee168be0973ed57a34cc4c663d9032591739340067fb4f7957df521dedd0b7d6).
The original new-build wrapper is unchanged in that archive and still
rejects 26A434. This one-job branch instead requires precisely 26A434.
A missing or different runtime is UNTESTED, not a pass.

Comparator: on one real fixture window on standard hosted xcode-27,
compare native AppKit software, actual completed Metal drawable, and
isolated WKWebView. Inspect exact window identity and geometry in both
external APIs before interpreting either. Compare with WK's own snapshot
only after both external reads. Require valid native/DOM state and exact
compilation/runner provenance. Do not treat artifact upload as success.

* If AppKit and Metal are present in both but external WK foreground is
  missing with positive internal WK and DOM, examine WebKit presentation
  to the external compositor. This does not by itself identify whether the
  on-screen composite or capture sampling loses that layer.
* If AppKit is present and both Metal and WK are missing in both external
  captures, while command completion and internal WebKit are positive,
  investigate a shared accelerated presentation or capture path.
* If the two capture paths disagree, investigate the exact affected API.
* If AppKit, DOM, Metal completion, external identity/geometry, or
  necessary internal WK controls are unavailable, classify the relevant
  inference as inconclusive. A Metal device name is not presentation proof.
  All markers present would mean this fixture did not reproduce the
  signature, not that #36 is fixed or that CRW Safari/installed app passed.

No app install, package build, capture of other apps, system/TCC changes,
desktop dump, private inputs, network dependency in fixture or local GUI.
Standard runner only. One first exact branch push; reruns rejected. The
existing normal Ubuntu Verify will run incidentally and is not suppressed.
No changes to main/develop, packages, existing workflows or formal gates. Disposable window and
build dir; only eight allowlisted diagnostic evidence files for 3 days.

Local review: run the shell policy test and, on an ARM64 Mac with Xcode,
the old archive's self-test for 14 synthetic pixel/geometry checks; that
does not launch any windows. Do not set GitHub identity values to run the
GUI locally. Use actual build/geometry receipts for runtime diagnosis.
