# CRW #36: integrated LaunchServices comparison candidate, HOLD

Not the already-run focus comparator. Does not include CRW, a DMG, Safari UI,
application release gates or a proposed product behavior change. New branch only,
standard hosted xcode-27 actual old 26A434. Exactly one first push plus normal Ubuntu Verify.

The ordinary LaunchServices launch targets only the disposable, test-signed own
bundle under the isolated runner temp. Same non-root UID on console and in
WindowServer, known Aqua domain, actual regular activation policy and on-screen
window, and independent TCC preflight are mandatory. If environment delivery,
normal own package initiation, policy or actual state fails, STOP without granting
or circumventing rights. No accessibility automation, input injection, other-app
activation, Gatekeeper/TCC overrides or physical Mac GUI.

A0/A1/A1r exact same-window inactive comparison must all be valid and reproduce
selective loss before the external collector asks LaunchServices to reopen the same
exact URL and already-running process. On its own normal reopen callback, the fixture may make only its exact window key; callback count and actual active/key remain separate. No substitutions or new instance counted.
Both external capture APIs use the prior focus candidate capturePair body
byte-for-byte. B/C/A2 preserve stable visible geometry and native, Metal and WK
qualifications and the same always-recorded app+DOM epochs. C is own responder
request only after verified active/unfocused B. A2 is own deactivation only if
actually active. Internal WK snapshot after all external stages. If active/key
and focus changed together, do not attribute one factor. If no achieved active state,
A2 is unreturned/unavailable rather than causal evidence. Pure fixed-order evidence
does not by itself isolate individual renderer/compositor or establish a fix.

Location of production candidate, conditional on positive evidence only:
desktop/macos/App.swift showSettings and applicationShouldHandleReopen. Honor
normal explicit user reopen; no forced activation from background, and retain
native DMG acceptance. Existing layer-backed WK host is not missing. If properly
active/focused B still fails, do not treat a focus edit as fix.

Apple: https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration/activates
Apple launch environment limitation: https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration/environment
Read-only session keys: https://developer.apple.com/documentation/coregraphics/window-server-session-properties
This commit requires ARM64 exact headless validation and independent review before
any new authorization. No packaging or #37 changes.
