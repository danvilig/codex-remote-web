import AppKit
import CoreGraphics
import Darwin
import Dispatch
import Foundation
import WebKit

private let ownBundle = "local.crw.ci.owned-display-aba"
private let launcherArg = "--hosted-display-launchservices"
private let childArg = "--hosted-display-attested-child"

private struct ChildReport: Codable {
    let pid: Int32
    let initialPolicy: String
    let fixture: OwnDisplayReceipt
}
private struct LaunchReport: Encodable {
    let launch: String
    let app: ChildReport?

    private enum CodingKeys: String, CodingKey { case launch, app }
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(launch, forKey: .launch)
        if let app {
            try fields.encode(app, forKey: .app)
        } else {
            // The bounded reader requires both keys, including an explicit null.
            try fields.encodeNil(forKey: .app)
        }
    }
}
private func terminateLauncher(_ state: String, _ app: ChildReport? = nil) -> Never {
    let receipt = LaunchReport(launch: state, app: app)
    guard let bytes = try? JSONEncoder().encode(receipt), bytes.count < 4096 else { exit(70) }
    print(String(decoding: bytes, as: UTF8.self))
    fflush(stdout)
    exit(app?.fixture.disposition == "complete" ? 0 : 70)
}
private struct PrivateRecords {
    let base: URL
    init?(bundle: URL) {
        let parent = bundle.deletingLastPathComponent()
        var info = stat()
        guard lstat(parent.path, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR), info.st_mode & 0o077 == 0
        else { return nil }
        base = parent
    }

    func write(_ name: String, _ data: Data, limit: Int) -> Bool {
        guard !data.isEmpty, data.count <= limit else { return false }
        let url = base.appendingPathComponent(name)
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, data.count) == data.count }
    }

    func read(_ name: String, limit: Int) -> Data? {
        let url = base.appendingPathComponent(name)
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_mode & 0o077 == 0,
              info.st_size > 0, info.st_size <= off_t(limit) else { return nil }
        let size = Int(info.st_size)
        var bytes = [UInt8](repeating: 0, count: size)
        let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, size) }
        return count == size ? Data(bytes) : nil
    }
}

private func terminateChild(_ records: PrivateRecords, _ policy: String, _ state: String,
                            _ fixture: OwnDisplayReceipt? = nil) -> Never {
    let report = ChildReport(pid: getpid(), initialPolicy: policy,
                             fixture: fixture ?? .init(disposition: state, internalPaint: false, samples: []))
    guard let bytes = try? JSONEncoder().encode(report), records.write("fixture-receipt", bytes, limit: 3800)
    else { exit(70) }
    exit(report.fixture.disposition == "complete" ? 0 : 70)
}

@MainActor
private final class DisplayDelegate: NSObject, NSApplicationDelegate {
    let records: PrivateRecords
    init(records: PrivateRecords) { self.records = records }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(5))
            let ownPID = Data("\(getpid())\n".utf8)
            while clock.now < deadline && records.read("launch-ack", limit: 32) != ownPID {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard records.read("launch-ack", limit: 32) == ownPID
            else { terminateChild(records, "notObserved", "launchAttestationMissing") }
            // Registration through LaunchServices is observed, not substituted for genuine focus.
            let policy: String
            switch NSApp.activationPolicy() {
            case .regular: policy = "regular"
            case .accessory: policy = "accessory"
            case .prohibited: policy = "prohibited"
            @unknown default: policy = "unknown"
            }
            guard policy == "regular" else { terminateChild(records, policy, "initialPolicyNotRegular") }
            guard CGPreflightScreenCaptureAccess()
            else { terminateChild(records, policy, "captureAccessUnavailable") }
            let fixture = OwnedFixture()
            let result: OwnDisplayReceipt?
            var failure = "fixtureSetupUnavailable"
            do {
                do { try fixture.show() }
                catch let error as ScalarFault {
                    switch error {
                    case .probe: failure = "fixtureMetalSetup"
                    case .identity: failure = "fixtureActivationPolicy"
                    default: break
                    }
                    throw error
                }
                failure = "fixtureAwaitingInitialState"
                let target = try await fixture.awaitInitialFocus(onFailure: { failure = $0 })
                result = await runOwnDisplayABA(fixture: fixture, target: target)
            } catch {
                result = nil
            }
            fixture.close()
            terminateChild(records, policy, failure, result)
        }
    }
}

@MainActor
private final class WorkspaceResult {
    var received = false
    var launched: NSRunningApplication?
}
@MainActor
private func launchOnce(bundle: URL, binary: URL, records: PrivateRecords, environment: [String:String]) async -> Never {
    let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(29))
    let arrival = clock.now.advanced(by: .seconds(5)), result = WorkspaceResult()
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    config.allowsRunningApplicationSubstitution = false
    config.addsToRecentItems = false
    config.promptsUserIfNeeded = false
    config.activates = true
    config.arguments = [childArg]
    let keys = ["PATH", "HOME", "TMPDIR", "LC_ALL", "CI", "GITHUB_ACTIONS", "RUNNER_ENVIRONMENT", "RUNNER_OS", "RUNNER_ARCH",
                "GITHUB_REPOSITORY", "GITHUB_ACTOR", "GITHUB_REF", "GITHUB_WORKFLOW_REF", "GITHUB_EVENT_NAME", "GITHUB_RUN_ATTEMPT",
                "GITHUB_JOB", "GITHUB_RUN_ID", "GITHUB_SHA", "GITHUB_WORKFLOW_SHA"]
    config.environment = environment.filter { keys.contains($0.key) }
    NSWorkspace.shared.openApplication(at: bundle, configuration: config) { app, error in
        Task { @MainActor in
            result.launched = error == nil ? app : nil
            result.received = true
        }
    }
    while !result.received && clock.now < arrival { try? await Task.sleep(for: .milliseconds(20)) }
    guard result.received else { terminateLauncher("launchCallbackUnavailable") }
    guard let app = result.launched else { terminateLauncher("launchRejected") }
    let pid = app.processIdentifier
    guard pid > 1, pid != getpid(), app.bundleIdentifier == ownBundle,
          app.bundleURL?.resolvingSymlinksInPath().path == bundle.path,
          app.executableURL?.resolvingSymlinksInPath().path == binary.path
    else { terminateLauncher("launchIdentityMismatch") }

    let acknowledged = records.write("launch-ack", Data("\(pid)\n".utf8), limit: 32)
    if acknowledged {
        while !app.isTerminated && clock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }
    if !app.isTerminated {
        // This is the exact previously verified object, never a name-wide or unverified PID kill.
        _ = app.forceTerminate()
        let cleanup = clock.now.advanced(by: .seconds(2))
        while !app.isTerminated && clock.now < cleanup { try? await Task.sleep(for: .milliseconds(20)) }
        terminateLauncher(app.isTerminated ? "ownedLaunchForceStopped" : "ownedTerminationUnconfirmed")
    }
    guard acknowledged, let bytes = records.read("fixture-receipt", limit: 3800),
          let report = try? JSONDecoder().decode(ChildReport.self, from: bytes), report.pid == pid
    else { terminateLauncher("ownedLaunchNoReceipt") }
    terminateLauncher("ownedLaunchExited", report)
}

@main
struct LaunchEntry {
    @MainActor static func main() {
        let e = ProcessInfo.processInfo.environment
        let args = Array(CommandLine.arguments.dropFirst())
        let branch = "refs/heads/codex/crw36-owned-display-launch"
        let repo = "danvilig/codex-remote-web"
        let workflow = repo + "/.github/workflows/crw36-owned-display-launch.yml@" + branch
        guard args == [launcherArg] || args == [childArg],
              geteuid() > 0, getpid() > 1, Bundle.main.bundleIdentifier == ownBundle,
              e["CI"] == "true", e["GITHUB_ACTIONS"] == "true",
              e["RUNNER_ENVIRONMENT"] == "github-hosted", e["RUNNER_OS"] == "macOS", e["RUNNER_ARCH"] == "ARM64",
              e["GITHUB_REPOSITORY"] == repo, e["GITHUB_ACTOR"] == "danvilig",
              e["GITHUB_REF"] == branch, e["GITHUB_WORKFLOW_REF"] == workflow,
              e["GITHUB_EVENT_NAME"] == "push", e["GITHUB_RUN_ATTEMPT"] == "1", e["GITHUB_JOB"] == "owned_display_launch_once",
              let run = e["GITHUB_RUN_ID"], !run.isEmpty, run.utf8.allSatisfy({ (48...57).contains($0) }),
              let sha = e["GITHUB_SHA"], sha.utf8.count == 40,
              sha.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              e["GITHUB_WORKFLOW_SHA"] == sha,
              let binary = Bundle.main.executableURL?.resolvingSymlinksInPath()
        else { exit(64) }
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard let records = PrivateRecords(bundle: bundle) else { exit(64) }
        let launcher = args == [launcherArg]
        let watchdog = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "crw36.display.launch.deadline"))
        watchdog.setEventHandler { _exit(74) }
        watchdog.schedule(deadline: .now() + .seconds(launcher ? 32 : 25))
        watchdog.resume()
        func gate(_ reason: String) -> Never {
            if launcher { terminateLauncher(reason) }
            terminateChild(records, "notObserved", reason)
        }

        var size = 128
        var build = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &build, &size, nil, 0) == 0,
              String(cString: build) == OwnedEntryGate.osBuild,
              Bundle(for: WKWebView.self).object(forInfoDictionaryKey: "CFBundleVersion") as? String == OwnedEntryGate.wkBuild
        else { gate("runtimeUnavailable") }
        var info = stat()
        guard lstat("/dev/console", &info) == 0,
              TrustedConsoleGate.facts(effective: geteuid(), console: info.st_uid,
                                       CGSessionCopyCurrentDictionary() as? [String: Any])?.admitted == true
        else { gate("consoleUnavailable") }
        guard CGPreflightScreenCaptureAccess() else { gate("captureAccessUnavailable") }
        if launcher {
            Task { @MainActor in await launchOnce(bundle: bundle, binary: binary, records: records, environment: e) }
            let keepAlive = Timer(timeInterval: 32, repeats: false) { _ in }
            RunLoop.main.add(keepAlive, forMode: .default)
            withExtendedLifetime((keepAlive,watchdog)) { RunLoop.main.run() }
            terminateLauncher("launcherLoopReturned")
        }
        let app = NSApplication.shared
        let delegate = DisplayDelegate(records: records)
        app.delegate = delegate
        withExtendedLifetime((delegate,watchdog)) { app.run() }
        terminateChild(records, "notObserved", "fixtureAppLoopReturned")
    }
}
