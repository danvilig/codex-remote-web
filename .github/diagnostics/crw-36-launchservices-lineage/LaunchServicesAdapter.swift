import AppKit
import CoreGraphics
import Foundation

// Review-only console/identity/config adapter; the executable exposes only headless tests.
// No live call is wired. Actual test must involve narrowly approved CI only.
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
// NOT invoked by the executable. Requires separately reviewed caller with a signed,
// digest-checked owned test bundle, actual TCC preflight already passed, and a live
// same-window baseline. Existing activation frontmost policy is not overridden.
@MainActor func requestOnlyExactExisting(_ expected: TargetProcess, session: Session) async throws {
    let env = ProcessInfo.processInfo.environment
    guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
        env["GITHUB_REPOSITORY"] == "danvilig/codex-remote-web", env["GITHUB_REF"] == "refs/heads/codex/macos27-launchservices-lineage-26a434",
        env["GITHUB_RUN_ATTEMPT"] == "1", kernelBuild() == "26A434", session.admitted,
        expected.bundleIdentifier == "com.danvilig.crw36.synthetic-launchservices-control",
        let temp = env["RUNNER_TEMP"] else { throw GateFault() }
    let root = URL(fileURLWithPath:temp,isDirectory:true).resolvingSymlinksInPath().path + "/"
    let b = URL(fileURLWithPath:expected.bundlePath,isDirectory:true)
    guard b.path.hasPrefix(root), b.lastPathComponent == "CRW-LaunchServices-Control.app",
        b.resolvingSymlinksInPath().path == expected.bundlePath,
        expected.executablePath == b.path + "/Contents/MacOS/CRWFocusControl",
        Bundle(url:b)?.bundleIdentifier == expected.bundleIdentifier
    else { throw GateFault() }
    let ws = NSWorkspace.shared
    guard exactExisting(ws.runningApplications.compactMap(identity), expected)
    else { throw GateFault() }
    let running: NSRunningApplication = try await withCheckedThrowingContinuation { cb in
        ws.openApplication(at:b, configuration:configuration(activates:true)) { app, error in
            if let error { cb.resume(throwing:error) }
            else if let app { cb.resume(returning:app) }
            else { cb.resume(throwing:GateFault()) }
        }
    }
    // Same process is necessary, not sufficient. Actual active/key/DOM epochs remain
    // to be observed by the same-window fixture before interpreting any A/B difference.
    guard sameLaunchedProcess(identity(running), expected) else { throw GateFault() }
}
@MainActor func lsAdapterTests() throws {
        var n=0
        func expect(_ cond:Bool, _ name:String) throws {
            guard cond else { throw GateFault() }
            n += 1; print("PASS \(name)")
        }
        let id="com.danvilig.crw36.synthetic-launchservices-control"
        let base="/disposable/CRW-LaunchServices-Control.app"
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
let diagnosticBundleID = "com.danvilig.crw36.synthetic-launchservices-control"

@MainActor func exactBundle(_ raw: String) throws -> URL {
    guard let temp = ProcessInfo.processInfo.environment["RUNNER_TEMP"] else { throw GateFault() }
    let root = URL(fileURLWithPath:temp,isDirectory:true).resolvingSymlinksInPath().path + "/"
    let b = URL(fileURLWithPath:raw,isDirectory:true)
    guard b.path.hasPrefix(root), b.lastPathComponent == "CRW-LaunchServices-Control.app",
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
        && e["GITHUB_REF"]=="refs/heads/codex/macos27-launchservices-lineage-26a434"
        && e["GITHUB_RUN_ATTEMPT"]=="1" && kernelBuild()=="26A434"
}
func qualifiedIdle(_ records:[Phase:Observation]) -> Bool {
    for phase in [Phase.a0,.a1,.a1r] {
        guard let x=records[phase], x.state == .inactive, x.pixels == .foregroundMissing else { return false }
    }
    return true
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
func blockedOutput(_ output:URL, _ message:String) {
    let target=output.appendingPathComponent("fixture-reopen.txt")
    try? Data((message+"\n").utf8).write(to:target,options:.atomic)
}
func lsIntegrationTests() throws {
    func expect(_ x:Bool, _ name:String) throws {
        guard x else { throw Fault("FAIL LS integrated test: " + name) }
        print("PASS LS integrated \(name)")
    }
    let m=Observation(state:.inactive,pixels:.foregroundMissing)
    let no=Observation(state:.unavailable,pixels:.foregroundMissing)
    let restored=Observation(state:.inactive,pixels:.foregroundPresent)
    try expect(qualifiedIdle([.a0:m,.a1:m,.a1r:m]),"three verified inactive observations admit reopen")
    try expect(!qualifiedIdle([.a0:m,.a1:m]),"second idle sham missing denies reopen")
    try expect(!qualifiedIdle([.a0:m,.a1:no,.a1r:m]),"unobserved state denies reopen")
    try expect(!qualifiedIdle([.a0:m,.a1:m,.a1r:restored]),"spontaneous foreground restoration denies reopen")
    let path="/sandbox/CRW-LaunchServices-Control.app"
    let exact=TargetProcess(pid:812,bundleIdentifier:diagnosticBundleID,bundlePath:path,
        executablePath:path + "/Contents/MacOS/CRWFocusControl")
    let substitute=TargetProcess(pid:812,bundleIdentifier:diagnosticBundleID,bundlePath:"/substitute.app",
        executablePath:"/substitute.app/Contents/MacOS/CRWFocusControl")
    try expect(inactiveLaunchReceipt(exact,bundlePath:path)?.requestedForeground==false,"owned exact package records initial background-only request")
    try expect(inactiveLaunchReceipt(substitute,bundlePath:path)==nil,"ordinary launch substitution denied")
    try expect(inactiveLaunchReceipt(nil,bundlePath:path)==nil,"ordinary launch refusal denied")
    try expect(!exactExisting([substitute],exact),"wrong existing path cannot receive reopen")
    try expect(!sameLaunchedProcess(substitute,exact),"post-reopen identity change does not count")
    print("PASS 9 integrated LaunchServices gates; no app launched or real session read")
}
