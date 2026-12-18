# CRW #36: capture-style discriminator (offline candidate)

Base: the public diagnostic commit `318eb0a8`; reuse its exact OwnedFixture,
OwnedWindowCapture and CanonicalScore. The detached candidate adds a separate fixture, scalar reducer and strictly
single-attempt diagnostic workflow. It does not modify any existing workflow,
production source, the DMG, the old receipt schema or the old entry gates.

A0/A1 use the old desktop-independent **own window**. B uses display style
with exactly that same window, on the redacted primary-display token from
`SCShareableContent.currentProcess`. The source rectangle is that window's
exact rectangle; menu, cursor, clicks, children, microphone and audio are
off. Existing permission must pass the nonprompting preflight. No full
desktop, picker, permission requests, fallback, or image output. Missing
access, mismatched ownership/geometry/phase, capture error or inconsistent
markers means inconclusive, not a missing-WebKit result.

Run `python3 tests/diagnostics/crw36-display-style/verify_pair.py --self-test`
for offline scalar controls. Run `python3 -B -I tests/diagnostics/crw36-display-style/run_pair.py --offline-self-test` for inert process/receipt controls.

After independent review only: one new branch-creation push, one commit with
parent exactly `318eb0a854d45702a9a19d80847df8d85c5732bc`. The dedicated standard
hosted `xcode-27` job compiles and checks its new ad-hoc-signed fixture bundle,
then performs one gated A/B/A only with the exact OS/WebKit and console.
If the new bundle has no existing ScreenCaptureKit access, stop without a
prompt. `compile`, `captureGate` and `pixels` remain separate scalar outcomes.
No rerun, no packaged product changes or release/required-check wiring.

Only A0/B/A1 = absent/shown/absent under all controls indicates a guest
capture-style difference on this fixture. All missing remains unresolved;
all shown means baseline not reproduced. An internal WebKit paint is not a
host framebuffer. The installed, unchanged DMG is not owned by the fixture
process; the separate three-stage DMG visual gate remains unchanged.

Capability caveat: the [primary-image source](https://raw.githubusercontent.com/actions/runner-images/2edc268/images/macos/scripts/build/configure-tccdb-macos.sh)
documents provider preapproval for the responsible runner process; it is not
proof that this fresh bundle passes the nonprompting preflight or has a
redacted display. Treat the first hosted attempt as compile/capability;
pixel evidence is conditional, never use a permission or identity workaround.
