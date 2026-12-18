import CoreGraphics
import Darwin
import Foundation
import ScreenCaptureKit

// Compile beside the exact reviewed owned fixture. No entry point in this file.
struct OwnDisplaySample: Codable {
    let arm: String
    let phase: Int
    let nonce: Int
    let scale: Int
    let width: Int
    let height: Int
    let appKitAndMetal: Bool
    let webBackdrop: Bool
    let foreground: String
    let issued: UInt64
    let returned: UInt64
    let checked: UInt64
}

struct OwnDisplayReceipt: Codable {
    let disposition: String
    let internalPaint: Bool
    let samples: [OwnDisplaySample]
}

private enum OwnDisplayFault: String, Error {
    case captureAccessUnavailable, ownedWindowUnavailable, exactDisplayUnavailable, invalidEvidence, frameworkUnavailable
}

@available(macOS 15.0, *)
@MainActor
func runOwnDisplayABA(fixture: OwnedFixture, target: ExactTarget) async -> OwnDisplayReceipt {
    do {
        // Check only. Never request permissions, use the picker, or enumerate a full desktop.
        guard CGPreflightScreenCaptureAccess() else { throw OwnDisplayFault.captureAccessUnavailable }
        let layout = try FixedLayout(dx: target.native.offset.x, dy: target.native.offset.y)
        let phase = 2
        try await fixture.require(target)
        fixture.surface.setPhase(phase)
        fixture.surface.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        var samples: [OwnDisplaySample] = []
        for arm in ["A0", "B", "A1"] {
            try await fixture.require(target)
            let view = try await SCShareableContent.currentProcess
            let matches = view.windows.filter { $0.windowID == target.native.id }
            guard matches.count == 1, let window = matches.first,
                  window.frame == target.native.frame, window.owningApplication?.processID == getpid()
            else { throw OwnDisplayFault.ownedWindowUnavailable }
            let (windowFilter, cfg, width, height) = try exactOwnedWindowCapture(
                window: window, ownPID: getpid(), ownWindowID: target.native.id,
                ownBounds: target.native.frame, beforeAndAfterRecorder: { _ in fixture.validateNative(target) })
            guard Double(width) / 640 == target.native.scale else { throw OwnDisplayFault.invalidEvidence }
            cfg.includeChildWindows = false
            cfg.showMouseClicks = false
            let filter: SCContentFilter
            var displayIdentity: (CGDirectDisplayID, CGRect)?
            if arm == "B" {
                let id = CGMainDisplayID()
                let rect = CGDisplayBounds(id)
                let crop = target.native.frame
                let displays = view.displays.filter { $0.displayID == id }
                guard id != 0, displays.count == 1, let display = displays.first,
                      rect.origin == .zero, !rect.isEmpty, !rect.isInfinite, display.frame == rect,
                      rect.contains(crop), crop == crop.integral
                else { throw OwnDisplayFault.exactDisplayUnavailable }
                filter = SCContentFilter(display: display, including: [window])
                filter.includeMenuBar = false
                guard filter.contentRect == rect, Double(filter.pointPixelScale) == target.native.scale
                else { throw OwnDisplayFault.exactDisplayUnavailable }
                cfg.sourceRect = crop // primary-display logical points, exact zero-origin display only
                cfg.ignoreShadowsDisplay = true
                cfg.ignoreGlobalClipDisplay = false
                displayIdentity = (id, rect)
            } else {
                filter = windowFilter
            }
            try await fixture.require(target)
            guard CGPreflightScreenCaptureAccess() else { throw OwnDisplayFault.captureAccessUnavailable }
            let issued = mach_absolute_time()
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            let returned = mach_absolute_time()
            try await fixture.require(target)
            guard image.width == width, image.height == height,
                  CGPreflightScreenCaptureAccess() else { throw OwnDisplayFault.invalidEvidence }
            if let (id, rect) = displayIdentity {
                guard CGMainDisplayID() == id, CGDisplayBounds(id) == rect
                else { throw OwnDisplayFault.exactDisplayUnavailable }
            }
            let score = try scoreOneShot(image, layout: layout) // image is never stored or exported
            guard score.phase == phase, score.nonce == 0,
                  score.nativeAndMetal, score.backdrop, score.foreground != .ambiguous
            else { throw OwnDisplayFault.invalidEvidence }
            samples.append(.init(arm: arm, phase: phase, nonce: 0, scale: width / 640, width: width, height: height,
                                 appKitAndMetal: score.nativeAndMetal, webBackdrop: score.backdrop,
                                 foreground: score.foreground.rawValue, issued: issued, returned: returned,
                                 checked: mach_absolute_time()))
        }
        try await fixture.require(target)
        let internalPaint = try await fixture.proveWKPaint()
        try await fixture.require(target)
        return .init(disposition: "complete", internalPaint: internalPaint, samples: samples)
    } catch let reason as OwnDisplayFault {
        return .init(disposition: reason.rawValue, internalPaint: false, samples: [])
    } catch {
        // No OS error strings, screenshots, fallbacks, or retries.
        return .init(disposition: OwnDisplayFault.frameworkUnavailable.rawValue, internalPaint: false, samples: [])
    }
}
