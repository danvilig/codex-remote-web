import AppKit
import CoreGraphics
import Darwin
import Foundation
import WebKit

@MainActor
final class OwnedApplicationDelegate:NSObject,NSApplicationDelegate {
    let facts:RunFacts
    let processStart:UInt64
    init(_ f:RunFacts,processStart:UInt64) {facts=f;self.processStart=processStart}
    func applicationDidFinishLaunching(_ notification:Notification) {
        Task { @MainActor in
            do {
                let report=try await HostedRunner(facts:facts,processStart:processStart).run()
                let e=JSONEncoder();e.outputFormatting=[.sortedKeys]
                let b=try e.encode(report)
                // Receipt contains only predeclared scalars and synthetic own
                // marker counts; no exported image or stream recording.
                print(String(decoding:b,as:UTF8.self))
                fflush(stdout)
                exit(report.verdict==Verdict.inconclusive.rawValue ? 70 : 0)
            } catch let f as ScalarFault {
                fputs("INCONCLUSIVE harness state "+f.rawValue+"\n",stderr);exit(70)
            } catch {
                fputs("INCONCLUSIVE capture/fixture framework evidence unavailable\n",stderr);exit(70)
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
        // CLI refusals do not query capture availability or app windows.
        let facts=RunFacts(environment:ProcessInfo.processInfo.environment,uid:geteuid(),pid:getpid(),
                           bundleID:Bundle.main.bundleIdentifier,systemBuild:build(),
                           kitBuild:Bundle(for:WKWebView.self).object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "unknown")
        guard OwnedEntryGate.mode(arguments:args,facts:facts) == .hosted else {
            fputs("REFUSED: exact dedicated hosted diagnostic only; no window or capture initialized\n",stderr);exit(64)
        }
        let processStart=mach_absolute_time()
        let processCap=OwnProcessWatchdog(seconds:30,status:74)
        // Non-prompting only: do not call CGRequestScreenCaptureAccess or change
        // permissions, never open a GUI if approved hosted access is absent.
        guard consoleFacts()?.admitted==true,CGPreflightScreenCaptureAccess() else {
            fputs("INCONCLUSIVE hosted console/capture preflight unavailable; no prompt requested\n",stderr);exit(70)
        }
        let application=NSApplication.shared
        let delegate=OwnedApplicationDelegate(facts,processStart:processStart);application.delegate=delegate
        withExtendedLifetime((delegate,processCap)) { application.run() }
        exit(70) // Returning without a verified lifecycle cannot be success.
    }
}
