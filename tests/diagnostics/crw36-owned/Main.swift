import AppKit
import CoreGraphics
import Darwin
import Foundation
import WebKit

@MainActor
final class OwnedApplicationDelegate:NSObject,NSApplicationDelegate {
    let facts:RunFacts
    let processStart:UInt64
    let trace:OwnedStageTrace
    init(_ f:RunFacts,processStart:UInt64,trace:OwnedStageTrace) {facts=f;self.processStart=processStart;self.trace=trace}
    func applicationDidFinishLaunching(_ notification:Notification) {
        trace.mark(.appLaunched)
        Task { @MainActor in
            do {
                let report=try await HostedRunner(facts:facts,processStart:processStart,trace:trace).run()
                let e=JSONEncoder();e.outputFormatting=[.sortedKeys]
                let b=try e.encode(report)
                // Receipt contains only predeclared scalars and synthetic own
                // marker counts; no exported image or stream recording.
                print(String(decoding:b,as:UTF8.self))
                fflush(stdout)
                exit(report.verdict==Verdict.inconclusive.rawValue ? 70 : 0)
            } catch is ScalarFault {
                trace.stop(.ownedInvariant)
            } catch {
                trace.stop(.frameworkUnavailable)
            }
        }
    }
}
@main
struct Entry {
    static func build() -> String {
        var size=128
        var chars=[CChar](repeating:0,count:size)
        if sysctlbyname("kern.osversion",&chars,&size,nil,0) != 0 {return "unknown"}
        return String(cString:chars)
    }
    static func consoleFacts() -> ConsoleFacts? {
        var info=stat()
        guard lstat("/dev/console",&info)==0,
              let session=CGSessionCopyCurrentDictionary() as? [String:Any],
              let uid=session["kCGSSessionUserIDKey"] as? UInt32,
              let onConsole=session["kCGSSessionOnConsoleKey"] as? Bool,
              let loginDone=session["kCGSSessionLoginDoneKey"] as? Bool else {return nil}
        return ConsoleFacts(effective:geteuid(),console:info.st_uid,session:uid,
                            onConsole:onConsole,loginDone:loginDone)
    }
    @MainActor static func main() {
        let args=Array(CommandLine.arguments.dropFirst())
        if args==["--offline-self-test"] {
            do { try NewOfflineControls.run();return }
            catch { fputs("Offline controls failed: \(error)\n",stderr);exit(65) }
        }
        if args==["--offline-test-watchdog-expiry"] {
            // Exercise the actual independent timeout while the main thread
            // is blocked; no UI/WindowServer/AppKit objects initialized.
            let timer=OwnProcessWatchdog(seconds:1,status:75)
            withExtendedLifetime(timer) { Thread.sleep(forTimeInterval:5) }
            exit(66)
        }
        if args==["--offline-test-watchdog-cancel"] {
            let timer=OwnProcessWatchdog(seconds:1,status:75)
            timer.cancel();Thread.sleep(forTimeInterval:1.10)
            return
        }
        // Off-path CLIs do not create stdout trace, request capture or see windows.
        guard args==["--hosted-own-window-once"] else {
            fputs("REFUSED: exact dedicated hosted diagnostic only; no window or capture initialized\n",stderr);exit(64)
        }
        let trace=OwnedStageTrace()
        trace.mark(.childEntry)
        // This mode still refuses before AppKit before exact host identity.'
        let facts=RunFacts(environment:ProcessInfo.processInfo.environment,uid:geteuid(),pid:getpid(),
                           bundleID:Bundle.main.bundleIdentifier,systemBuild:build(),
                           kitBuild:Bundle(for:WKWebView.self).object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "unknown")
        guard OwnedEntryGate.mode(arguments:args,facts:facts) == .hosted else {
            trace.stop(.entryRejected,64)
        }
        trace.mark(.identityAdmitted)
        let processStart=mach_absolute_time()
        let processCap=OwnProcessWatchdog(seconds:30,status:74)
        // Non-prompting only: do not call CGRequestScreenCaptureAccess or change
        // permissions, never open a GUI if approved hosted access is absent.
        guard consoleFacts()?.admitted==true else {trace.stop(.consoleUnavailable)}
        trace.mark(.consoleAdmitted)
        guard CGPreflightScreenCaptureAccess() else {trace.stop(.existingAccessUnavailable)}
        trace.mark(.existingAccessAdmitted)
        let application=NSApplication.shared
        let delegate=OwnedApplicationDelegate(facts,processStart:processStart,trace:trace);application.delegate=delegate
        withExtendedLifetime((delegate,processCap)) { application.run() }
        trace.stop(.noFinalReceipt) // Returning without a verified lifecycle cannot be success.
    }
}
