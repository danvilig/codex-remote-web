import AppKit
import CoreGraphics
import Foundation

// Retains exact guarded ordinary own app startup from the prior comparator.
// There is no reopen, key-focus intervention or state request after startup.
struct GateFault: Error {}

struct Session {
    let euid: UInt32
    let consoleOwner: UInt32?
    let windowServerUID: UInt32?
    let onConsole: Bool?
    let loginDone: Bool?
    let aquaDomain: Bool?
    var admitted: Bool {
        euid > 0 && consoleOwner == euid && windowServerUID == euid
          && onConsole == true && loginDone == true && aquaDomain == true
    }
}
struct TargetProcess: Equatable,Codable {
    let pid: Int32
    let bundleIdentifier: String
    let bundlePath: String
    let executablePath: String
}
func exactExisting(_ rows: [TargetProcess], _ expected: TargetProcess) -> Bool {
    guard expected.pid > 1 else { return false }
    let same = rows.filter { $0.bundleIdentifier == expected.bundleIdentifier }
    return same.count == 1 && same[0] == expected
}
func sameLaunchedProcess(_ found: TargetProcess?, _ expected: TargetProcess) -> Bool {
    expected.pid > 1 && found == expected
}
func readConsoleSession(aquaDomain: Bool?) -> Session {
    // Caller supplies only the Boolean receipt from a bounded read-only login domain
    // preflight. Neither the full session dictionary nor the service domain is exported.
    let uid = geteuid()
    let owner = try? FileManager.default.attributesOfItem(atPath: "/dev/console")[.ownerAccountID] as? NSNumber
    let ws = CGSessionCopyCurrentDictionary() as? [String: Any]
    return Session(euid:uid, consoleOwner:owner?.uint32Value,
        windowServerUID:(ws?[kCGSessionUserIDKey] as? NSNumber)?.uint32Value,
        onConsole:ws?[kCGSessionOnConsoleKey] as? Bool,
        loginDone:ws?[kCGSessionLoginDoneKey] as? Bool, aquaDomain:aquaDomain)
}
func kernelBuild() -> String? {
    var size = 128
    var buf = [CChar](repeating:0,count:size)
    return sysctlbyname("kern.osversion",&buf,&size,nil,0)==0 ? String(cString:buf) : nil
}
@MainActor func configuration(activates: Bool) -> NSWorkspace.OpenConfiguration {
    let c = NSWorkspace.OpenConfiguration()
    c.activates = activates
    c.addsToRecentItems = false
    c.allowsRunningApplicationSubstitution = false
    c.createsNewApplicationInstance = false
    c.hides = false
    c.hidesOthers = false
    c.promptsUserIfNeeded = false
    return c
}
@MainActor func identity(_ app: NSRunningApplication) -> TargetProcess? {
    guard let bid = app.bundleIdentifier, let b = app.bundleURL, let e = app.executableURL else { return nil }
    return TargetProcess(pid: app.processIdentifier, bundleIdentifier: bid,
        bundlePath:b.resolvingSymlinksInPath().path, executablePath:e.resolvingSymlinksInPath().path)
}
@MainActor func lsAdapterTests() throws {
        var n=0
        func expect(_ cond:Bool, _ name:String) throws {
            guard cond else { throw GateFault() }
            n += 1; print("PASS \(name)")
        }
        let id="com.danvilig.crw36.synthetic-outer-host"
        let base="/disposable/CRW-Outer-Host-Control.app"
        let exe=base+"/Contents/MacOS/CRWFocusControl"
        func target(_ pid:Int32=123, _ b:String="", _ e:String="") -> TargetProcess {
            TargetProcess(pid:pid,bundleIdentifier:id,bundlePath:b.isEmpty ? base:b,executablePath:e.isEmpty ? exe:e)
        }
        let good=target(), goodSession=Session(euid:501,consoleOwner:501,windowServerUID:501,onConsole:true,loginDone:true,aquaDomain:true)
        try expect(goodSession.admitted,"matching console, WindowServer and Aqua identity")
        try expect(!Session(euid:0,consoleOwner:0,windowServerUID:0,onConsole:true,loginDone:true,aquaDomain:true).admitted,"root session refused")
        try expect(!Session(euid:501,consoleOwner:502,windowServerUID:501,onConsole:true,loginDone:true,aquaDomain:true).admitted,"different console owner refused")
        try expect(!Session(euid:501,consoleOwner:501,windowServerUID:nil,onConsole:true,loginDone:true,aquaDomain:true).admitted,"unknown WindowServer UID refused")
        try expect(!Session(euid:501,consoleOwner:501,windowServerUID:501,onConsole:false,loginDone:true,aquaDomain:true).admitted,"non-console session refused")
        try expect(!Session(euid:501,consoleOwner:501,windowServerUID:501,onConsole:true,loginDone:false,aquaDomain:true).admitted,"not logged in refused")
        try expect(!Session(euid:501,consoleOwner:501,windowServerUID:501,onConsole:true,loginDone:true,aquaDomain:nil).admitted,"unknown Aqua domain refused")
        try expect(exactExisting([good],good),"unique exact existing process")
        try expect(!exactExisting([good,target(124)],good),"duplicate same bundle identity refused")
        try expect(!exactExisting([target(123,"/other.app")],good),"same PID but wrong bundle refused")
        try expect(!exactExisting([target(123,"","/other.exec")],good),"same PID but wrong executable refused")
        try expect(!sameLaunchedProcess(target(124),good),"unexpected new instance refused")
        try expect(!sameLaunchedProcess(nil,good),"no returned process refused")
        let a=configuration(activates:false), b=configuration(activates:true)
        try expect(!a.activates && b.activates,"background launch and foreground request distinct")
        try expect(!a.promptsUserIfNeeded && !b.promptsUserIfNeeded && !a.createsNewApplicationInstance && !b.createsNewApplicationInstance &&
                   !a.allowsRunningApplicationSubstitution && !b.allowsRunningApplicationSubstitution &&
                   !a.hidesOthers && !b.hidesOthers && !a.addsToRecentItems && !b.addsToRecentItems,
                   "both configurations refuse prompt/alternate instance/other apps/recent-items")
        print("PASS \(n) review-only controls; no console-session read, no NSWorkspace open, no GUI requested")

}

struct LaunchReceipt: Codable {
    let identity: TargetProcess
    let requestedForeground: Bool
}
let diagnosticBundleID = "com.danvilig.crw36.synthetic-outer-host"

@MainActor func exactBundle(_ raw: String) throws -> URL {
    guard let temp = ProcessInfo.processInfo.environment["RUNNER_TEMP"] else { throw GateFault() }
    let root = URL(fileURLWithPath:temp,isDirectory:true).resolvingSymlinksInPath().path + "/"
    let b = URL(fileURLWithPath:raw,isDirectory:true)
    guard b.path.hasPrefix(root), b.lastPathComponent == "CRW-Outer-Host-Control.app",
        b.path == b.resolvingSymlinksInPath().path,
        let bundle = Bundle(url:b), bundle.bundleIdentifier == diagnosticBundleID,
        bundle.executableURL?.resolvingSymlinksInPath().path == b.path + "/Contents/MacOS/CRWFocusControl"
    else { throw GateFault() }
    return b
}
func verifiedSession() throws -> Session {
    let launchctl = Process()
    launchctl.executableURL = URL(fileURLWithPath:"/bin/launchctl")
    launchctl.arguments = ["print","gui/\(geteuid())"]
    launchctl.standardOutput = FileHandle.nullDevice
    launchctl.standardError = FileHandle.nullDevice
    try launchctl.run()
    launchctl.waitUntilExit()
    let session = readConsoleSession(aquaDomain:launchctl.terminationStatus == 0)
    guard session.admitted else { throw Fault("STOP: no positively matched own console/WindowServer/Aqua session") }
    return session
}
func ownCI() -> Bool {
    let e = ProcessInfo.processInfo.environment
    return e["GITHUB_ACTIONS"]=="true" && e["RUNNER_ENVIRONMENT"]=="github-hosted"
        && e["GITHUB_REPOSITORY"]=="danvilig/codex-remote-web"
        && e["GITHUB_REF"]=="refs/heads/codex/macos27-outer-host-26a434"
        && e["GITHUB_RUN_ATTEMPT"]=="1" && kernelBuild()=="26A434"
}
func inactiveLaunchReceipt(_ candidate: TargetProcess?, bundlePath: String) -> LaunchReceipt? {
    guard let c=candidate, c.pid>1, c.bundleIdentifier==diagnosticBundleID,
          c.bundlePath==bundlePath, c.executablePath==bundlePath + "/Contents/MacOS/CRWFocusControl"
    else { return nil }
    return LaunchReceipt(identity:c,requestedForeground:false)
}
func readReceipt(_ output:URL) throws -> LaunchReceipt {
    try JSONDecoder().decode(LaunchReceipt.self,from:Data(contentsOf:output.appendingPathComponent("fixture-launch.json")))
}
@MainActor func initialLaunch(bundlePath:String, output:URL) async throws {
    _ = try verifiedSession()
    guard CGPreflightScreenCaptureAccess() else { throw Fault("STOP: external reader preflight denied; no app launch") }
    let b = try exactBundle(bundlePath)
    let ws = NSWorkspace.shared
    guard ws.runningApplications.filter({$0.bundleIdentifier==diagnosticBundleID}).isEmpty
    else { throw Fault("STOP: fixture identity already exists; refusing duplicate") }
    let c = configuration(activates:false)
    c.arguments = ["--serve", output.path]
    let e=ProcessInfo.processInfo.environment
    let allowed = ["GITHUB_ACTIONS","RUNNER_ENVIRONMENT","GITHUB_REPOSITORY","GITHUB_REF","GITHUB_RUN_ATTEMPT","RUNNER_TEMP"]
    c.environment = Dictionary(uniqueKeysWithValues: allowed.compactMap { key in e[key].map { (key,$0) } })
    guard c.environment.count == allowed.count else { throw Fault("STOP: missing exact scoped launch context") }
    let running: NSRunningApplication = try await withCheckedThrowingContinuation { cb in
        ws.openApplication(at:b,configuration:c) { app,error in
            if let error { cb.resume(throwing:error) }
            else if let app { cb.resume(returning:app) }
            else { cb.resume(throwing:GateFault()) }
        }
    }
    guard let receipt=inactiveLaunchReceipt(identity(running),bundlePath:b.path)
    else { throw Fault("STOP: LaunchServices returned wrong or substituted app; never capture it") }
    let enc=JSONEncoder()
    enc.outputFormatting=[.prettyPrinted,.sortedKeys]
    try enc.encode(receipt).write(to:output.appendingPathComponent("fixture-launch.json"),options:.atomic)
    print("Initially requested ordinary non-activating launch, owner PID=\(receipt.identity.pid); actual state measured separately")
}
@MainActor func stopOwned(_ output:URL) {
    guard let receipt=try? readReceipt(output), !receipt.requestedForeground,
          (try? exactBundle(receipt.identity.bundlePath)) != nil
    else { return }
    guard let app=NSRunningApplication(processIdentifier:receipt.identity.pid), identity(app)==receipt.identity
    else { return }
    // Only the verified owned fixture; no PID signal or force terminate.
    _ = app.terminate()
}
