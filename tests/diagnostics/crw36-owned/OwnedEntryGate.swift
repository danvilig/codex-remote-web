import Foundation

struct RunFacts {
    let environment:[String:String]
    let uid:UInt32
    let pid:Int32
    let bundleID:String?
    let systemBuild:String
    let kitBuild:String
}
enum EntryMode:Equatable { case offline,hosted,refused }
struct ConsoleFacts {
    let effective,console,session:UInt32
    let onConsole,loginDone:Bool
    var admitted:Bool { effective>0 && effective==console && effective==session && onConsole && loginDone }
}
enum OwnedEntryGate {
    static let bundle="local.crw.ci.owned-window-liveframe"
    static let osBuild="26A434"
    static let wkBuild="22625.1.29.11.28"
    static let ref="refs/heads/codex/macos27-owned-consolekey-26a434"
    static let path="danvilig/codex-remote-web/.github/workflows/crw36-owned-consolekey.yml@"+ref
    static func mode(arguments:[String], facts:RunFacts) -> EntryMode {
        if arguments == ["--offline-self-test"] { return .offline }
        let e=facts.environment
        guard arguments == ["--hosted-own-window-once"],
              facts.uid > 0, facts.pid > 1, facts.bundleID==bundle,
              facts.systemBuild==osBuild,facts.kitBuild==wkBuild,
              e["GITHUB_ACTIONS"]=="true",e["CI"]=="true",e["RUNNER_OS"]=="macOS",e["RUNNER_ARCH"]=="ARM64",
              e["RUNNER_ENVIRONMENT"]=="github-hosted",e["GITHUB_REPOSITORY"]=="danvilig/codex-remote-web",
              e["GITHUB_REF"]==ref,e["GITHUB_WORKFLOW_REF"]==path,e["GITHUB_EVENT_NAME"]=="push",
              e["GITHUB_RUN_ATTEMPT"]=="1",let job=e["GITHUB_JOB"],job=="owned_window_once",
              let id=e["GITHUB_RUN_ID"],!id.isEmpty,id.utf8.allSatisfy({$0>=48 && $0<=57}),
              let sha=e["GITHUB_SHA"],sha.utf8.count==40,
              sha.utf8.allSatisfy({($0>=48 && $0<=57) || ($0>=97 && $0<=102)}),
              e["GITHUB_WORKFLOW_SHA"]==sha else { return .refused }
        return .hosted
    }
}

struct Challenge:Equatable { let epoch:Int; let nonce:Int; let issuedAt:UInt64 }
struct ObservedFrame {
    let witness: Witness
    let callbackAt: UInt64
    var counts:[Count] = []
    var foregroundProof:ForegroundProof? = nil
}
enum ScalarFault: String, Error {
    case identity, streamProtocol, overBudget, invalidTimestamp, invalidStreamFrame, lifecycle, phaseTimeout, probe, stateChanged
}

// Values only. Never references a sample buffer or image.
struct FrameGate {
    private(set) var callbacks=0
    private(set) var complete=0
    private(set) var matched=0
    private(set) var lastDisplay:UInt64=0
    private(set) var stopped=false
    private var stopping=false
    private var sawStarted=false
    private var latestCallback:UInt64=0
    private var challenge:Challenge?
    private var value:ObservedFrame?
    private(set) var fault:ScalarFault?
    mutating func fail(_ f:ScalarFault) { if fault==nil {fault=f} }
    mutating func arm(_ c:Challenge) {
        guard fault==nil,!stopped,!stopping,challenge==nil,value==nil,(0...2).contains(c.epoch),
              (0...1).contains(c.nonce),c.issuedAt>0 else { fail(.lifecycle); return }
        challenge=c
    }
    mutating func disarm() { challenge=nil;value=nil }
    mutating func beginStop() { disarm();stopping=true }
    mutating func fenceStop(at tick:UInt64) {
        guard stopping,!stopped,tick>=latestCallback else {fail(.lifecycle);return}
        disarm();stopped=true
    }
    mutating func frameStarted() {
        guard !stopping,!stopped,!sawStarted,complete==0 else {fail(.lifecycle);return}
        sawStarted=true
    }
    mutating func frameStopped() {
        if !stopping {fail(.lifecycle)}
    }
    mutating func receive(foreign:Bool=false) -> Bool {
        callbacks+=1
        if callbacks>144 { fail(.overBudget) }
        if foreign { fail(.identity) }
        return fault==nil
    }
    mutating func frame(_ f:ObservedFrame) {
        let w=f.witness
        guard fault==nil else {return}
        guard !stopped else { fail(.lifecycle);return }
        guard w.tick>lastDisplay,w.tick <= f.callbackAt,f.callbackAt>=latestCallback else { fail(.invalidTimestamp);return }
        lastDisplay=w.tick;latestCallback=f.callbackAt;complete+=1
        guard let c=challenge, value==nil,w.tick>c.issuedAt,w.finalNativePhase==c.epoch,w.nativeNonce==c.nonce
        else {return}
        value=f;matched+=1
    }
    mutating func take() throws -> ObservedFrame? {
        if let fault {throw fault}
        guard let found=value else {return nil}
        disarm();return found
    }
    func requireCleanStop() throws {
        if let fault {throw fault}
        guard stopped,challenge==nil,value==nil else {throw ScalarFault.lifecycle}
    }
}
