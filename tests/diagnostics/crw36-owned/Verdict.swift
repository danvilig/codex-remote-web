import Foundation

// Test-only reducer. Cannot capture, modify or open any window.
enum MarkState: String { case shown, absent, ambiguous }
enum Verdict: String {
    case inconclusive, sharedExternalLossWithFreshFrames, streamRecoversForeground,
         oneShotLossNotReproducedWithoutStream, streamStateAssociatedWithBothReaders
}
struct Witness {
    let tick: UInt64             // WindowServer displayTime (stream); callback time (one-shot)
    let finalNativePhase: Int    // pixel-decoded distinctive marker, not commanded state
    let nativeNonce: Int         // independent pixel-decoded marker; 0 before, 1 after
    let nativeAndMetalControls: Bool
    let webBackdrop: Bool
    let foreground: MarkState   // all predetermined disjoint WK foreground ROIs
}
struct ThreePhase {
    let epoch: Int
    let readyAt: UInt64          // own DOM barrier plus native phase/nonce presentation request
    let endedAt: UInt64          // measured same target/state strictly after last witness
    let identicalTargetVisibleBeforeAfter: Bool
    let before: Witness          // stream nonce 0, with its own complete Mach display time
    let oneShotRequestAt: UInt64
    let oneShot: Witness         // same nonce 0; callback timed, not presumed display time
    let afterPulseAt: UInt64     // after one-shot returns, change ONLY native nonce to 1
    let after: Witness           // stream nonce 1; actively provoked fresh complete frame
}
struct NoStreamControl {
    let epoch: Int              // -1 pre-stream, +3 after stop; other epochs belong to stream
    let readyAt: UInt64
    let requestAt: UInt64
    let witness: Witness
    let endedAt: UInt64
    let identicalTargetVisibleBeforeAfter: Bool
    let streamAbsentVerified: Bool
}
struct TemporalControls {
    let beforeStarting: NoStreamControl
    let startAcknowledgedAt: UInt64
    let stopAcknowledgedAt: UInt64
    let afterStopping: NoStreamControl
}

func decide(_ phases: [ThreePhase], controls: TemporalControls, independentlyPaintedOwnWebView: Bool) -> Verdict {
    let pre=controls.beforeStarting, post=controls.afterStopping
    func eligible(_ x: NoStreamControl, epoch: Int) -> Bool {
        x.epoch == epoch && x.streamAbsentVerified && x.identicalTargetVisibleBeforeAfter &&
        x.readyAt > 0 && x.readyAt < x.requestAt && x.requestAt < x.witness.tick && x.witness.tick < x.endedAt &&
        x.witness.nativeNonce == 0 && x.witness.finalNativePhase == epoch &&
        x.witness.nativeAndMetalControls && x.witness.webBackdrop && x.witness.foreground != .ambiguous
    }
    guard phases.map(\.epoch) == [0, 1, 2], independentlyPaintedOwnWebView,
          eligible(pre,epoch:-1), eligible(post,epoch:3),
          pre.endedAt < controls.startAcknowledgedAt,
          controls.stopAcknowledgedAt < post.readyAt,
          pre.witness.foreground == post.witness.foreground else { return .inconclusive }
    var precedingEnd=controls.startAcknowledgedAt
    var positiveStream=true, missingStream=true, positiveOnce=true, missingOnce=true
    for phase in phases {
        let a=phase.before, shot=phase.oneShot, b=phase.after
        guard phase.identicalTargetVisibleBeforeAfter,
              precedingEnd < phase.readyAt,
              phase.readyAt < a.tick, a.tick < phase.oneShotRequestAt,
              phase.oneShotRequestAt < shot.tick, shot.tick < phase.afterPulseAt,
              phase.afterPulseAt < b.tick, b.tick < phase.endedAt,
              a.nativeNonce == 0, shot.nativeNonce == 0, b.nativeNonce == 1,
              [a, shot, b].allSatisfy({ $0.finalNativePhase == phase.epoch && $0.nativeAndMetalControls && $0.webBackdrop }),
              a.foreground == b.foreground,
              ![a,shot,b].contains(where:{$0.foreground == .ambiguous}) else { return .inconclusive }
        precedingEnd=phase.endedAt
        positiveStream=positiveStream && a.foreground == .shown
        missingStream=missingStream && a.foreground == .absent
        positiveOnce=positiveOnce && shot.foreground == .shown
        missingOnce=missingOnce && shot.foreground == .absent
    }
    guard precedingEnd < controls.stopAcknowledgedAt else { return .inconclusive }
    if pre.witness.foreground == .shown { return .oneShotLossNotReproducedWithoutStream }
    if positiveStream && missingOnce { return .streamRecoversForeground }
    if missingStream && missingOnce { return .sharedExternalLossWithFreshFrames }
    if positiveStream && positiveOnce { return .streamStateAssociatedWithBothReaders }
    return .inconclusive
}
