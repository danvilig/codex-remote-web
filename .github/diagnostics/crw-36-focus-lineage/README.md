# CRW #36: staged focus comparator candidate, HOLD

Unpushed and unexecuted. The old arm's independent first run proved selective
WK foreground loss with native AppKit and actual Metal present; both external
APIs returned 0/250880 differing decoded pixels. This is test-only.
Reference job https://github.com/danvilig/codex-remote-web/actions/runs/50027255131/job/154215577391 .

One identical fixture window, hosted 26A434 only. A0/A1/A1r: initial idle plus
two same-order idle shams. B: request only own app activation and key state.
C: own WK first responder only if B achieved active/key with no DOM focus.
A2: request only own app deactivation if active; return is not guaranteed.
Except explicit state requests, all arms share settle timing and the order
CG CLI then SCK. Window ID/PID/frame/scale, visible DOM and WK build, fixed marker
geometry/readiness and native AppKit/Metal controls are checked. Require pre/post
stable actual active/key/responder/focus with native and DOM transition epochs.
No TCC configuration or prompt, input synthesis, other window activation,
CRW binary, DMG or custom display. Exactly one internal WK snapshot after all
external captures. Missing TCC preflight does not start a window. Treat A2
unreturned separately; a comparison without reversal remains association.

The source has Swift synthetic ABI and state tests to run headlessly on a
connected ARM64 macOS computer. Linux static tests do not establish Swift
compile/availability or real AppKit notification semantics. Do not push
before local ARM64 review succeeds and the exact candidate is separately
approved. New proposed first-push isolated workflow (4-minute cap, standard
xcode-27 only). Normal existing Ubuntu Verify would not be suppressed.
No existing workflows, packages, protected branches or required gates edited.
