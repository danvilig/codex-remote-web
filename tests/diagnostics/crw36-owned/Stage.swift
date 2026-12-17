import Darwin
import Foundation

// Monotonic finite state, output relative elapsed time only. No raw error,
// names, window enumeration, file access, privilege, or capture in this class.
enum OwnedStage:Int, CaseIterable {
    case childEntry,identityAdmitted,consoleAdmitted,existingAccessAdmitted,
         appLaunched,ownFilterReady,baselineQualified,streamStarted,
         stopRequested,streamDrained,reversalChecked,internalChecked
}
enum OwnedStop:Int {
    case entryRejected=1,consoleUnavailable,existingAccessUnavailable,
         ownedInvariant,frameworkUnavailable,noFinalReceipt
}
@MainActor
final class OwnedStageTrace {
    private let start=ContinuousClock.now
    private var index = -1
    private var terminal=false
    private func elapsed() -> Int64 {
        let d=start.duration(to:.now).components
        return 1000*d.seconds+d.attoseconds/1_000_000_000_000_000
    }
    // This returns no data from frameworks / user sessions. Progress signals
    // cannot make unqualified raster/temporal evidence positive.
    func mark(_ stage:OwnedStage) {
        guard !terminal,stage.rawValue==index+1 else { _exit(71) }
        index=stage.rawValue
        print("{\"stage\":\(index),\"elapsedMs\":\(elapsed())}")
        fflush(stdout)
    }
    func stop(_ reason:OwnedStop,_ status:Int32=70) -> Never {
        guard !terminal,index>=0 else {_exit(71)}
        terminal=true
        print("{\"stop\":\(reason.rawValue),\"stage\":\(index),\"elapsedMs\":\(elapsed())}")
        fflush(stdout)
        exit(status)
    }
}
