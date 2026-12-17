# CRW #36: outer AppKit hosting differential, local review only

Foundation is the already executed isolated synthetic comparator
afbb97989793dc41bf6047e8ff714dd60080192d, not product code. The only
tested standard GitHub host for this lineage remains 27.0.1 (26A434).
The last focus fixture showed persistent external foreground loss while
regular app, window key, first responder and DOM focus were all true.

Build on Apple Silicon, without any UI:
  mkdir cache
  xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos15 \
    -module-cache-path "$PWD/cache" main.swift OwnedLaunch.swift OuterLayer.swift \
    -o own-outer-host-test
  ./own-outer-host-test --self-test

This proposal adds only an exact branch-scoped workflow, no release gate, source of customer
content or approved live execution. Do not start the .app or invoke live
preflight, serve, external capture, or normal launch on a personal Mac.
Any future hosted experiment needs exact independent review and one
approved isolated standard job. Owned launch identity remains exact.
No TCC changes, forced activation, global display or other windows.

Four steps on the same visible, active own WKWebView, with the same
DOM, frame, process, input state, and reader body as before:
  A0 initial inherited/flattened outer host
  A1 same elapsed/layout/redraw sham without changing backing mode
  B  set only the existing NSView outer host wantsLayer=true
  A2 reset wantsLayer=false and require real prior ancestry return

The common, known window content root stays layer-backed and unchanged.
The own in-wrapper control is an extra native colored marker outside
web content, but inside the host. Require both capture APIs to preserve
all five control ROIs (2 AppKit, Metal, precise new host marker and WK
background); same WK instance and layer anchor; topology .superlayer
chain and accompanying actual .presentation() chain through the own
backing sentinel for B. Layer-ID entries are weak and expose ordinal
tokens, never addresses or WebKit private internals. For A2 require the
exact original ancestry and missing pixels. If A0/A1 do not reproduce
with a valid measured active state, no topology perturbation is issued.
WK internal snapshot only after finishing all valid external stages.

Known caveats: inheritance may not yield a different attached sentinel,
A2 may not restore original layers, and actual presentation APIs may
supply no valid topology. All are Inconclusive. B-only improvement that
does not reverse is also Inconclusive. True B/A2 qualifies outer
configuration dependence of external pixels, not physical scanout,
specific WebKit mechanisms, product fix, or DMG acceptance. No repeated
focus/permission experiments. Native acceptance should wait for a
verified newer hosted guest, not just a newer SDK.

Primary sources:
https://developer.apple.com/documentation/appkit/nsview/wantslayer
https://developer.apple.com/documentation/quartzcore/calayer/presentation()
https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/mac/WebViewImpl.mm#L1414-L1460
