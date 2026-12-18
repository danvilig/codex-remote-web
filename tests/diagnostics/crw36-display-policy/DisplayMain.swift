import AppKit
import CoreGraphics
import Darwin
import Dispatch
import Foundation
import WebKit

private let ownBundle = "local.crw.ci.owned-display-aba"

private func finish(_ disposition: String, _ evidence: OwnDisplayReceipt? = nil) -> Never {
    let receipt = evidence ?? .init(disposition: disposition, internalPaint: false, samples: [])
    guard let data = try? JSONEncoder().encode(receipt) else { exit(70) }
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
    exit(receipt.disposition == "complete" ? 0 : 70)
}

@MainActor
private final class DisplayDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            // Use the product's observed policy, not the setter's return value.
            guard NSApp.activationPolicy() == .regular else { finish("fixtureActivationReadback") }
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
            finish(failure, result)
        }
    }
}

@main
struct DisplayEntry {
    @MainActor static func main() {
        let e = ProcessInfo.processInfo.environment
        let branch = "refs/heads/codex/crw36-owned-display-policy"
        let repo = "danvilig/codex-remote-web"
        let workflow = repo + "/.github/workflows/crw36-owned-display-policy.yml@" + branch
        guard Array(CommandLine.arguments.dropFirst()) == ["--hosted-display-aba-once"],
              geteuid() > 0, getpid() > 1, Bundle.main.bundleIdentifier == ownBundle,
              e["CI"] == "true", e["GITHUB_ACTIONS"] == "true",
              e["RUNNER_ENVIRONMENT"] == "github-hosted", e["RUNNER_OS"] == "macOS", e["RUNNER_ARCH"] == "ARM64",
              e["GITHUB_REPOSITORY"] == repo, e["GITHUB_ACTOR"] == "danvilig",
              e["GITHUB_REF"] == branch, e["GITHUB_WORKFLOW_REF"] == workflow,
              e["GITHUB_EVENT_NAME"] == "push", e["GITHUB_RUN_ATTEMPT"] == "1", e["GITHUB_JOB"] == "owned_display_policy_once",
              let run = e["GITHUB_RUN_ID"], !run.isEmpty, run.utf8.allSatisfy({ (48...57).contains($0) }),
              let sha = e["GITHUB_SHA"], sha.utf8.count == 40,
              sha.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              e["GITHUB_WORKFLOW_SHA"] == sha else { exit(64) }

        // Independent of the main actor; stdout is bounded by the caller as well.
        let watchdog = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "crw36.own-display.deadline"))
        watchdog.setEventHandler { _exit(74) }
        watchdog.schedule(deadline: .now() + .seconds(25))
        watchdog.resume()

        var size = 128
        var build = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &build, &size, nil, 0) == 0,
              String(cString: build) == OwnedEntryGate.osBuild,
              Bundle(for: WKWebView.self).object(forInfoDictionaryKey: "CFBundleVersion") as? String == OwnedEntryGate.wkBuild
        else { finish("runtimeUnavailable") }
        var info = stat()
        guard lstat("/dev/console", &info) == 0,
              TrustedConsoleGate.facts(effective: geteuid(), console: info.st_uid,
                                       CGSessionCopyCurrentDictionary() as? [String: Any])?.admitted == true
        else { finish("consoleUnavailable") }
        // Existing state only. The new bundle does not borrow another app's consent.
        guard CGPreflightScreenCaptureAccess() else { finish("captureAccessUnavailable") }
        let app = NSApplication.shared
        // Match desktop/macos/App.swift: request regular before the event loop.
        // The delegate and own-window checks still require actual effective state.
        _ = app.setActivationPolicy(.regular)
        let delegate = DisplayDelegate()
        app.delegate = delegate
        withExtendedLifetime((delegate, watchdog)) { app.run() }
        finish("fixtureAppLoopReturned")
    }
}
