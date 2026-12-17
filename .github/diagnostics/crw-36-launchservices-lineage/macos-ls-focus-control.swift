import AppKit
import CoreGraphics
import ImageIO
import Metal
import QuartzCore
import ScreenCaptureKit
import WebKit

// Test-only. Never shipped with CRW. GUI commands are for an isolated GitHub-hosted job.
struct Fault: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}
struct Rect: Codable {
    let x: Double, y: Double, w: Double, h: Double
    init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }
    init(_ r: CGRect) { self.init(r.minX, r.minY, r.width, r.height) }
    func moved(_ dx: Double, _ dy: Double) -> Self { .init(x + dx, y + dy, w, h) }
    var cg: CGRect { .init(x: x, y: y, width: w, height: h) }
}
struct Marker {
    let name: String, box: Rect, rgb: [Int], threshold: Double
    init(_ name: String, _ box: Rect, _ rgb: [Int], _ threshold: Double = 0.90) {
        self.name = name; self.box = box; self.rgb = rgb; self.threshold = threshold
    }
    func moved(_ dx: Double, _ dy: Double) -> Self { .init(name, box.moved(dx, dy), rgb, threshold) }
}
let nativeMarkers = [
    Marker("AppKit opaque", Rect(46, 62, 100, 35), [255, 128, 0]),
    Marker("AppKit text", Rect(36, 12, 208, 26), [255, 255, 255], 0.025)
]
let metalMarker = Marker("Metal opaque", Rect(366, 55, 135, 36), [0, 255, 255])
let webBox = Rect(20, 150, 600, 180)
let webMarkers = [
    Marker("WebKit background", Rect(480, 110, 50, 35), [20, 45, 100]),
    Marker("WebKit magenta", Rect(34, 32, 70, 38), [255, 0, 255]),
    Marker("WebKit green", Rect(170, 32, 70, 38), [0, 255, 0]),
    Marker("WebKit text", Rect(24, 108, 310, 47), [255, 255, 255], 0.025)
]
let html = """
<!doctype html><meta charset="utf-8">
<style>
body{margin:0;background:#142d64;color:white;font:bold 32px monospace}
i,b,span{position:absolute} i,b{top:22px;width:105px;height:62px}
i{left:24px;background:#f0f} b{left:160px;background:#0f0}
span{left:24px;top:110px}
</style><i></i><b></b><span id="marker">CRW WK TEXT</span>
<script>window.fixtureFocusEpoch=0; for (const e of ['focus','blur']) addEventListener(e,()=>window.fixtureFocusEpoch++,true);</script>
"""
struct AppPolicyReceipt: Codable {
    let fixturePID:Int32
    let before:Int, after:Int
    let requestReturned:Bool?
}
struct Target: Codable {
    let id: UInt32, pid: Int32, frame: Rect
    let offsetX: Double, offsetY: Double, scale: Double
    let appVisible: Bool, appActive: Bool, windowKey: Bool, windowOcclusionMask: UInt
    let metalDevice: String?, metalCommandCompleted: Bool
    let domVisibility: String, domFocus: Bool, domWidth: Double, domHeight: Double, domMarker: String
    let webKitBuild: String, systemBuild: String
    var webResponder: Bool? = nil
    var domReady: String? = nil
    var domMarkerBounds: [Double]? = nil
    var appFocusEpoch: Int? = nil
    var domFocusEpoch: Int? = nil
    var reopenCallbacks: Int? = nil
    var markers: [Marker] {
        (nativeMarkers + [metalMarker] + webMarkers.map { $0.moved(webBox.x, webBox.y) })
            .map { $0.moved(offsetX, offsetY) }
    }
}
enum Phase: String, CaseIterable {
    case a0, a1, a1r, b, c, a2
}
enum StateClass: String {
    case inactive, activeUnfocused, activeFocused, unavailable
}
func stateClass(_ t: Target) -> StateClass {
    guard t.appVisible && t.domVisibility == "visible" && t.domMarker == "CRW WK TEXT"
        && abs(t.domWidth - webBox.w) <= 1 && abs(t.domHeight - webBox.h) <= 1
        && t.metalCommandCompleted else { return .unavailable }
    if !t.appActive && !t.windowKey && !t.domFocus { return .inactive }
    if t.appActive && t.windowKey {
        if t.domFocus && t.webResponder == true { return .activeFocused }
        if !t.domFocus && t.webResponder == false { return .activeUnfocused }
    }
    return .unavailable
}
func sameIdentity(_ a: Target, _ b: Target) -> Bool {
    a.id == b.id && a.pid == b.pid && a.systemBuild == b.systemBuild && a.webKitBuild == b.webKitBuild
        && abs(a.frame.x-b.frame.x) < 0.1 && abs(a.frame.y-b.frame.y) < 0.1
        && abs(a.frame.w-b.frame.w) < 0.1 && abs(a.frame.h-b.frame.h) < 0.1
        && abs(a.offsetX-b.offsetX) < 0.1 && abs(a.offsetY-b.offsetY) < 0.1
        && abs(a.scale-b.scale) < 0.01 && a.metalDevice == b.metalDevice
        && a.domWidth == b.domWidth && a.domHeight == b.domHeight && a.domMarker == b.domMarker
        && a.domReady == "complete" && b.domReady == "complete"
        && a.domMarkerBounds != nil && a.domMarkerBounds == b.domMarkerBounds
}
func observedState(_ before: Target, _ after: Target, reference: Target) -> StateClass {
    guard sameIdentity(before, reference), sameIdentity(after, reference),
          before.windowOcclusionMask == after.windowOcclusionMask,
          before.webResponder == after.webResponder,
          before.appFocusEpoch != nil, before.appFocusEpoch == after.appFocusEpoch,
          before.domFocusEpoch != nil, before.domFocusEpoch == after.domFocusEpoch,
          before.reopenCallbacks != nil, before.reopenCallbacks == after.reopenCallbacks,
          stateClass(before) == stateClass(after) else { return .unavailable }
    return stateClass(before)
}
enum Pixels: String {
    case foregroundPresent, foregroundMissing, inconclusive
}
func externalPixels(_ pairs: [[Score]]) -> Pixels {
    guard pairs.count == 2, pairs.allSatisfy({ $0.count == 7 }),
          pairs.allSatisfy({ $0.prefix(4).allSatisfy(\.pass) }) else { return .inconclusive }
    if pairs.allSatisfy({ $0.suffix(3).allSatisfy(\.pass) }) { return .foregroundPresent }
    if pairs.allSatisfy({ $0.suffix(3).allSatisfy({ $0.matched == 0 }) }) { return .foregroundMissing }
    return .inconclusive
}
struct Observation {
    let state: StateClass
    let pixels: Pixels
}
enum FocusRead: String {
    case baselineOrShamInconclusive, internalReferenceInconclusive, activationTransitionUnavailable,
         controlInconclusive, activeFocusedStillMissing, focusedStateUnavailable,
         activeUnfocusedRestores, activeFocusedBundleRestores, wkFirstResponderRestores
}
enum ReversalRead: String {
    case notAnalyzed, unreturned, returnedWithLoss, returnedStillVisible, returnedInconclusive
}
func interpret(_ records: [Phase: Observation], internalPositive: Bool) -> (FocusRead,ReversalRead) {
    let invalid = Observation(state: .unavailable, pixels: .inconclusive)
    let a0 = records[.a0] ?? invalid, a1 = records[.a1] ?? invalid
    let a1r = records[.a1r] ?? invalid
    let b = records[.b] ?? invalid, c = records[.c] ?? invalid, a2 = records[.a2] ?? invalid
    guard a0.state == .inactive, a1.state == .inactive, a1r.state == .inactive,
          a0.pixels == .foregroundMissing, a1.pixels == .foregroundMissing, a1r.pixels == .foregroundMissing
    else { return (.baselineOrShamInconclusive, .notAnalyzed) }
    guard internalPositive else { return (.internalReferenceInconclusive, .notAnalyzed) }
    guard b.state == .activeUnfocused || b.state == .activeFocused
    else { return (.activationTransitionUnavailable, .notAnalyzed) }
    guard b.pixels != .inconclusive else { return (.controlInconclusive, .notAnalyzed) }
    let read: FocusRead
    if b.pixels == .foregroundPresent {
        read = b.state == .activeUnfocused ? .activeUnfocusedRestores : .activeFocusedBundleRestores
    } else if b.state == .activeFocused {
        read = .activeFocusedStillMissing
    } else if c.state != .activeFocused {
        read = .focusedStateUnavailable
    } else if c.pixels == .foregroundPresent {
        read = .wkFirstResponderRestores
    } else if c.pixels == .foregroundMissing {
        read = .activeFocusedStillMissing
    } else {
        read = .controlInconclusive
    }
    guard [.activeUnfocusedRestores,.activeFocusedBundleRestores,.wkFirstResponderRestores].contains(read)
    else { return (read, .notAnalyzed) }
    if a2.state != .inactive { return (read, .unreturned) }
    switch a2.pixels {
    case .foregroundMissing: return (read, .returnedWithLoss)
    case .foregroundPresent: return (read, .returnedStillVisible)
    case .inconclusive: return (read, .returnedInconclusive)
    }
}
func stateTests() throws {
    let im = Observation(state: .inactive, pixels: .foregroundMissing)
    let ip = Observation(state: .inactive, pixels: .foregroundPresent)
    let bu = Observation(state: .activeUnfocused, pixels: .foregroundMissing)
    let bp = Observation(state: .activeUnfocused, pixels: .foregroundPresent)
    let cm = Observation(state: .activeFocused, pixels: .foregroundMissing)
    let cp = Observation(state: .activeFocused, pixels: .foregroundPresent)
    let bad = Observation(state: .activeFocused, pixels: .inconclusive)
    func check(_ name: String, _ obs: [Phase:Observation], _ expected: FocusRead,
               _ expectedReturn: ReversalRead = .notAnalyzed, reference: Bool = true) throws {
        let out = interpret(obs, internalPositive: reference)
        guard out.0 == expected && out.1 == expectedReturn else { throw Fault("FAIL focus state \(name): \(out)") }
        print("PASS focus state \(name)")
    }
    try check("same-window activation restoration returns to old loss", [.a0:im,.a1:im,.a1r:im,.b:bp,.a2:im], .activeUnfocusedRestores,.returnedWithLoss)
    try check("non-return is residual not reversal", [.a0:im,.a1:im,.a1r:im,.b:bp,.a2:bp], .activeUnfocusedRestores,.unreturned)
    try check("return without loss is persistent refresh", [.a0:im,.a1:im,.a1r:im,.b:bp,.a2:ip], .activeUnfocusedRestores,.returnedStillVisible)
    try check("idle sham recovery invalidates association", [.a0:im,.a1:im,.a1r:ip,.b:bp,.a2:im], .baselineOrShamInconclusive)
    try check("missing internal invalidates comparison", [.a0:im,.a1:im,.a1r:im,.b:bp], .internalReferenceInconclusive,reference:false)
    try check("activation request refused", [.a0:im,.a1:im,.a1r:im,.b:im], .activationTransitionUnavailable)
    try check("focus request refused", [.a0:im,.a1:im,.a1r:im,.b:bu,.c:bu], .focusedStateUnavailable)
    try check("verified focus only restoration", [.a0:im,.a1:im,.a1r:im,.b:bu,.c:cp,.a2:im], .wkFirstResponderRestores,.returnedWithLoss)
    try check("verified focus insufficient", [.a0:im,.a1:im,.a1r:im,.b:bu,.c:cm], .activeFocusedStillMissing)
    try check("active and DOM focus changed together", [.a0:im,.a1:im,.a1r:im,.b:cp,.a2:im], .activeFocusedBundleRestores,.returnedWithLoss)
    try check("capture controls disagree or absent", [.a0:im,.a1:im,.a1r:im,.b:bad], .controlInconclusive)
    func fake(_ active: Bool, _ key: Bool, _ focus: Bool, _ responder: Bool, _ id: UInt32 = 42) -> Target {
        var t = Target(id:id, pid:123, frame:Rect(140,70,640,390), offsetX:0, offsetY:30, scale:1,
            appVisible:true, appActive:active, windowKey:key, windowOcclusionMask:2,
            metalDevice:"synthetic", metalCommandCompleted:true, domVisibility:"visible", domFocus:focus,
            domWidth:600, domHeight:180, domMarker:"CRW WK TEXT", webKitBuild:"synthetic", systemBuild:"26A434")
        t.webResponder=responder; t.domReady="complete"; t.domMarkerBounds=[24,110,200,40]
        t.appFocusEpoch=1; t.domFocusEpoch=2; t.reopenCallbacks=0
        return t
    }
    let idle = fake(false,false,false,false), active = fake(true,true,false,false), focused = fake(true,true,true,true)
    var drift = idle; drift.appFocusEpoch = 2
    var domDrift = focused; domDrift.domFocusEpoch = 3
    func assertState(_ name:String, _ cond:Bool) throws {
        guard cond else { throw Fault("FAIL measured focus gate " + name) }
        print("PASS measured focus gate " + name)
    }
    try assertState("inactive stable same window", observedState(idle,idle,reference:idle) == .inactive)
    try assertState("active survives pre/post observation", observedState(active,active,reference:idle) == .activeUnfocused)
    try assertState("verified WebKit responder and focus", observedState(focused,focused,reference:idle) == .activeFocused)
    try assertState("focus changes between paired reads", observedState(idle,active,reference:idle) == .unavailable)
    try assertState("reverted native transition caught by epoch", observedState(idle,drift,reference:idle) == .unavailable)
    try assertState("reverted DOM transition caught by epoch", observedState(focused,domDrift,reference:idle) == .unavailable)
    try assertState("wrong window identity", observedState(idle,fake(false,false,false,false,43),reference:idle) == .unavailable)
    try assertState("DOM focus without WK responder is unqualified", stateClass(fake(true,true,true,false)) == .unavailable)
    let full = [0,1,2,3,4,5,6].map { Score(name:String($0), matched:100,total:100,threshold:0.9) }
    let missing = Array(full.prefix(4)) + full.suffix(3).map { Score(name:$0.name,matched:0,total:100,threshold:0.9) }
    try assertState("external APIs agree on missing WK and real controls", externalPixels([missing,missing]) == .foregroundMissing)
    try assertState("external APIs disagree", externalPixels([full,missing]) == .inconclusive)
    try assertState("missing one external API is inconclusive", externalPixels([full]) == .inconclusive)
    print("PASS 22 interpretation and measured-state fixtures; no GUI invoked")
}
func waitForFile(_ url: URL, seconds: Int) async throws {
    for _ in 0..<(seconds * 5) {
        if FileManager.default.fileExists(atPath: url.path) { return }
        try await Task.sleep(for: .milliseconds(200))
    }
    throw Fault("bounded wait ended: \(url.lastPathComponent)")
}

struct Candidate {
    let id: UInt32, pid: Int32, layer: Int, onScreen: Bool, frame: Rect
}
func validate(_ c: Candidate, for t: Target) -> Bool {
    c.id == t.id && c.pid == t.pid && c.layer == 0 && c.onScreen && t.appVisible
        && abs(c.frame.x - t.frame.x) <= 2 && abs(c.frame.y - t.frame.y) <= 2
        && abs(c.frame.w - t.frame.w) <= 2 && abs(c.frame.h - t.frame.h) <= 2
        && (600...700).contains(c.frame.w)
        && (350...430).contains(c.frame.h)
}
func candidates(_ id: UInt32) -> [Candidate] {
    let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow, .excludeDesktopElements], id)
    return (rows as? [[String: Any]] ?? []).compactMap { row in
        guard let id = row[kCGWindowNumber as String] as? UInt32,
              let pid = row[kCGWindowOwnerPID as String] as? Int32,
              let layer = row[kCGWindowLayer as String] as? Int,
              let rawBounds = row[kCGWindowBounds as String] as? [String: CGFloat],
              let x = rawBounds["X"], let y = rawBounds["Y"], let w = rawBounds["Width"], let h = rawBounds["Height"]
        else { return nil }
        return Candidate(id: id, pid: pid, layer: layer, onScreen: row[kCGWindowIsOnscreen as String] as? Bool ?? false,
                         frame: Rect(x, y, w, h))
    }
}
func run(_ path: String, _ args: [String]) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    try p.run(); p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw Fault("process exit \(p.terminationStatus)") }
}
func readImage(_ url: URL) throws -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
    else { throw Fault("missing or undecodable PNG: \(url.lastPathComponent)") }
    return image
}
func saveImage(_ image: CGImage, _ url: URL) throws {
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw Fault("PNG encoder failed") }
    try png.write(to: url, options: .atomic)
}
struct Score {
    let name: String, matched: Int, total: Int, threshold: Double
    var pass: Bool { total > 0 && Double(matched) / Double(total) >= threshold }
}
func measure(_ image: CGImage, points: Rect, markers: [Marker]) throws -> [Score] {
    let w = image.width, h = image.height
    let sx = Double(w) / points.w, sy = Double(h) / points.h
    guard (0.9...3.1).contains(sx), (0.9...3.1).contains(sy), abs(sx - sy) <= 0.015 else {
        throw Fault("capture geometry mismatch: \(w)x\(h) for \(points.w)x\(points.h) points")
    }
    // Fixed top-left sRGB RGBA raster. Synthetic PNG roundtrip tests validate orientation.
    guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                             space: sRGB, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                CGImageAlphaInfo.premultipliedLast.rawValue),
          let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self) else {
        throw Fault("no sRGB RGBA buffer")
    }
    ctx.setBlendMode(.copy)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return try markers.map { m in
        let left = Int(ceil(m.box.x * sx)), right = Int(floor((m.box.x + m.box.w) * sx))
        let top = Int(ceil(m.box.y * sy)), bottom = Int(floor((m.box.y + m.box.h) * sy))
        guard left >= 0, top >= 0, right <= w, bottom <= h, left < right, top < bottom
        else { throw Fault("ROI outside capture: \(m.name)") }
        var good = 0
        for y in top..<bottom {
            for x in left..<right {
                let i = 4 * (y * w + x)
                if bytes[i+3] >= 250 && (0..<3).allSatisfy({ abs(Int(bytes[i+$0]) - m.rgb[$0]) <= 24 }) {
                    good += 1
                }
            }
        }
        return Score(name: m.name, matched: good, total: (bottom - top) * (right - left), threshold: m.threshold)
    }
}
func report(_ label: String, _ image: CGImage, _ points: Rect, _ markers: [Marker]) throws -> [Score] {
    let scores = try measure(image, points: points, markers: markers)
    for s in scores { print("\(label) \(s.name): \(s.matched)/\(s.total) \(s.pass ? "present" : "missing")") }
    return scores
}

final class SoftwareSurface: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.11, green: 0.14, blue: 0.18, alpha: 1).setFill()
        bounds.fill()
        NSColor(srgbRed: 1, green: 128.0 / 255, blue: 0, alpha: 1).setFill()
        CGRect(x: 36, y: 52, width: 150, height: 58).fill()
    }
}
@MainActor final class Fixture: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    let output: URL
    let window = NSWindow(contentRect: CGRect(x: 130, y: 140, width: 640, height: 360),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let web: WKWebView
    let gpu = MTLCreateSystemDefaultDevice()
    let metal = CAMetalLayer()
    var gpuCompleted = false
    var navigationHandled = false
    var focusEpoch = 0
    var acceptingOwnReopen = false
    var reopenCallbacks = 0
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows:Bool) -> Bool {
        // Ordinary AppKit reopen event for the test's own app/window only.
        guard acceptingOwnReopen, sender === NSApp, window.isVisible, !window.isMiniaturized else { return false }
        reopenCallbacks += 1
        window.makeKeyAndOrderFront(nil)
        return false
    }
    @objc func markFocusChange(_ note: Notification) { focusEpoch += 1 }

    init(output: URL) {
        self.output = output
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: webBox.cg, configuration: config)
        super.init()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(markFocusChange(_:)), name: name, object: NSApp)
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(markFocusChange(_:)), name: name, object: window)
        }
        // Absolute lifetime cap; no change to other applications or system services.
        DispatchQueue.main.asyncAfter(deadline: .now() + 110) { exit(4) }
        let root = SoftwareSurface(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let label = NSTextField(labelWithString: "CRW APPKIT")
        label.frame = CGRect(x: 36, y: 12, width: 210, height: 30)
        label.font = .monospacedSystemFont(ofSize: 24, weight: .bold)
        label.textColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        root.addSubview(label)
        let pane = NSView(frame: CGRect(x: 345, y: 40, width: 180, height: 72))
        pane.wantsLayer = true
        if let gpu {
            metal.device = gpu; metal.pixelFormat = .bgra8Unorm_srgb
            metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            metal.isOpaque = true; metal.frame = pane.bounds
            metal.allowsNextDrawableTimeout = true
            pane.layer?.addSublayer(metal)
        }
        root.addSubview(pane)
        web.navigationDelegate = self; root.addSubview(web)
        window.title = "CRW test-only compositor control"
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB; window.contentView = root
        window.makeKeyAndOrderFront(nil) // no activation request during the idle history
        if let q = gpu?.makeCommandQueue() {
            metal.drawableSize = CGSize(width: pane.bounds.width * window.backingScaleFactor,
                                        height: pane.bounds.height * window.backingScaleFactor)
            if let d = metal.nextDrawable(), let c = q.makeCommandBuffer() {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = d.texture
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .store
                pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 1, 1, 1)
                if let encoder = c.makeRenderCommandEncoder(descriptor: pass) {
                    encoder.endEncoding(); c.present(d)
                    c.addCompletedHandler { [weak self] buffer in
                        let completed = buffer.status == .completed
                        Task { @MainActor in self?.gpuCompleted = completed }
                    }
                    c.commit()
                }
            }
        }
        web.loadHTMLString(html, baseURL: nil)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !navigationHandled else { return }
        navigationHandled = true
        Task { @MainActor in
            do {
                for _ in 0..<18 {
                    if window.isVisible && window.isKeyWindow && window.occlusionState.contains(.visible) { break }
                    try await Task.sleep(for: .milliseconds(180))
                }
                // Same settle after no-op and real requests. A request is never a positive observation.
                var lastBefore: Target?
                for phase in Phase.allCases {
                    var request = "none (measurement-only)"
                    switch phase {
                    case .a0, .a1, .a1r: break
                    case .b:
                        acceptingOwnReopen = true
                        try Data().write(to:output.appendingPathComponent("ls-reopen-ready"),options:.atomic)
                        try await waitForFile(output.appendingPathComponent("ls-reopen-done"),seconds:22)
                        request = "ordinary own LaunchServices same-process reopen returned; verify actual OS state"
                    case .c:
                        if let previous = lastBefore, stateClass(previous) == .activeUnfocused,
                           NSApp.isActive && window.isKeyWindow {
                            let entered = window.makeFirstResponder(web)
                            request = "own makeFirstResponder(WK) returned \(entered)"
                        } else { request = "no first-responder request (B did not establish active/unfocused)" }
                    case .a2:
                        if NSApp.isActive { NSApp.deactivate(); request = "own NSApplication.deactivate"
                        } else { request = "no deactivation request (already inactive)" }
                    }
                    print("\(phase.rawValue) request: \(request)")
                    try await Task.sleep(for: .milliseconds(1500))
                    do {
                        let t = try await publish("\(phase.rawValue)-before")
                        lastBefore = t
                    } catch {
                        // A visible A2 can be unavailable after self-deactivation. Never raise another app.
                        print("\(phase.rawValue) before unavailable: \(error)")
                        try Data().write(to: output.appendingPathComponent("\(phase.rawValue)-unavailable"), options: .atomic)
                    }
                    try await waitForFile(output.appendingPathComponent("\(phase.rawValue)-captured"), seconds: 16)
                    do { _ = try await publish("\(phase.rawValue)-after") }
                    catch { print("\(phase.rawValue) after unavailable: \(error)") }
                    if phase == .b { acceptingOwnReopen = false }
                    try Data().write(to: output.appendingPathComponent("\(phase.rawValue)-state-done"), options: .atomic)
                }
                // The last external pair and post-state have finished; no earlier reference snapshot.
                try await takeInternalAfterExternal()
            } catch { fputs("fixture: \(error)\n", stderr); exit(3) }
        }
    }
    func publish(_ slot: String) async throws -> Target {
        let id = UInt32(window.windowNumber), pid = getpid()
        guard window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible),
              let cg = candidates(id).first(where: { $0.id == id && $0.pid == pid && $0.onScreen && $0.layer == 0 })
        else { throw Fault("own window never became visible") }
        let dom = try await web.evaluateJavaScript("""
          ({vis:document.visibilityState,focus:document.hasFocus(),w:innerWidth,h:innerHeight,
            marker:document.getElementById('marker')?.textContent ?? '',
            ready: document.readyState, focusEpoch: window.fixtureFocusEpoch, markerBounds: (() => {const r=document.getElementById('marker')?.getBoundingClientRect();
              return r ? [r.x,r.y,r.width,r.height] : null})()})
        """) as? [String: Any] ?? [:]
        let content = window.contentRect(forFrameRect: window.frame)
        let kit = Bundle(for: WKWebView.self).object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        var size = 256
        var build = [CChar](repeating: 0, count: size)
        let sys = sysctlbyname("kern.osversion", &build, &size, nil, 0) == 0 ? String(cString: build) : "unknown"
        var t = Target(id: id, pid: pid, frame: cg.frame, offsetX: content.minX - window.frame.minX,
                       offsetY: window.frame.maxY - content.maxY, scale: window.backingScaleFactor,
                       appVisible: window.isVisible, appActive: NSApp.isActive, windowKey: window.isKeyWindow,
                       windowOcclusionMask: window.occlusionState.rawValue,
                       metalDevice: gpu?.name, metalCommandCompleted: gpuCompleted,
                       domVisibility: dom["vis"] as? String ?? "unknown", domFocus: dom["focus"] as? Bool ?? false,
                       domWidth: dom["w"] as? Double ?? 0, domHeight: dom["h"] as? Double ?? 0,
                       domMarker: dom["marker"] as? String ?? "",
                       webKitBuild: kit, systemBuild: sys)
        t.webResponder = (window.firstResponder as? NSView).map { $0 === web || $0.isDescendant(of: web) } ?? false
        t.domReady = dom["ready"] as? String
        t.domMarkerBounds = dom["markerBounds"] as? [Double]
        t.appFocusEpoch = focusEpoch
        t.reopenCallbacks = reopenCallbacks
        t.domFocusEpoch = dom["focusEpoch"] as? Int
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try e.encode(t)
        try data.write(to: output.appendingPathComponent("fixture-target-\(slot).json"), options: .atomic)
        return t
    }
    func takeInternalAfterExternal() async throws {
        let request = output.appendingPathComponent("fixture-capture-complete")
        for _ in 0..<48 {
            if FileManager.default.fileExists(atPath: request.path) { break }
            try await Task.sleep(for: .seconds(1))
        }
        guard FileManager.default.fileExists(atPath: request.path) else {
            throw Fault("external capture never completed")
        }
        print("fixture post-capture: visible=\(window.isVisible) key=\(window.isKeyWindow) occlusionMask=\(window.occlusionState.rawValue)")
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = web.bounds; snapshot.afterScreenUpdates = true
        var internalSaved = false
        do {
            let wk = try await web.takeSnapshot(configuration: snapshot)
            if let rendered = wk.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                try saveImage(rendered, output.appendingPathComponent("fixture-wk-internal.png"))
                internalSaved = true
            }
        } catch { print("fixture internal snapshot failed: \((error as NSError).domain) \((error as NSError).code)") }
        try Data((internalSaved ? "saved" : "unavailable").utf8).write(
            to: output.appendingPathComponent("fixture-internal-complete"), options: .atomic
        )
    }
}

@available(macOS 15.0, *)
func capture(_ output: URL, owner: Int32) async throws -> Bool {
    let launch = try readReceipt(output)
    let policyFile=output.appendingPathComponent("fixture-app-policy.json")
    try await waitForFile(policyFile,seconds:12)
    let policy=try JSONDecoder().decode(AppPolicyReceipt.self,from:Data(contentsOf:policyFile))
    guard policy.fixturePID==owner, policy.after==Int(NSApplication.ActivationPolicy.regular.rawValue),
          policy.requestReturned != false
    else { throw Fault("STOP: exact fixture operating policy unconfirmed; no capture") }
    guard owner == launch.identity.pid, owner != getpid(), owner > 1, !launch.requestedForeground
    else { throw Fault("STOP: wrong initial fixture process") }
    guard CGPreflightScreenCaptureAccess() else { throw Fault("screen capture preflight denied; no prompt requested") }
    var reference: Target?
    var records: [Phase: Observation] = [:]
    for phase in Phase.allCases {
        let slot = phase.rawValue
        if phase == .b {
            try await waitForFile(output.appendingPathComponent("ls-reopen-ready"),seconds:5)
            guard qualifiedIdle(records) else {
                blockedOutput(output,"STOP: three visible inactive loss controls were not verified; no reopen issued")
                throw Fault("STOP: inactive comparison not qualified")
            }
            do {
                try await requestOnlyExactExisting(launch.identity,session:try verifiedSession())
                blockedOutput(output,"Ordinary own exact-URL LaunchServices reopen returned same process; actual foreground must be measured")
                try Data().write(to:output.appendingPathComponent("ls-reopen-done"),options:.atomic)
            } catch {
                blockedOutput(output,"STOP: own-process activation request refused, substituted, out of session, or uncertain; no retry")
                throw Fault("STOP: exact LaunchServices reopen not verified")
            }
        }
        let beforeURL = output.appendingPathComponent("fixture-target-\(slot)-before.json")
        let beforeAbsent = output.appendingPathComponent("\(slot)-unavailable")
        for _ in 0..<95 {
            if FileManager.default.fileExists(atPath: beforeURL.path)
                || FileManager.default.fileExists(atPath: beforeAbsent.path) { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        guard FileManager.default.fileExists(atPath: beforeURL.path)
              || FileManager.default.fileExists(atPath: beforeAbsent.path)
        else { throw Fault("phase \(slot) did not publish") }
        var before: Target?
        var pixels = Pixels.inconclusive
        if FileManager.default.fileExists(atPath: beforeURL.path) {
            let t = try JSONDecoder().decode(Target.self, from: Data(contentsOf: beforeURL))
            guard t.pid == owner, t.systemBuild == "26A434" else { throw Fault("wrong fixture PID/runtime") }
            if reference == nil { reference = t }
            before = t
            if let ref = reference, sameIdentity(t, ref) {
                pixels = try await capturePair(output, slot: slot, t: t)
            } else { print("\(slot) external capture skipped: target identity or metadata changed") }
        }
        try Data().write(to: output.appendingPathComponent("\(slot)-captured"), options: .atomic)
        try await waitForFile(output.appendingPathComponent("\(slot)-state-done"), seconds: 5)
        let afterFile = output.appendingPathComponent("fixture-target-\(slot)-after.json")
        let state: StateClass
        if let t = before, let ref = reference,
           let a = try? JSONDecoder().decode(Target.self, from: Data(contentsOf: afterFile)) {
            state = observedState(t, a, reference: ref)
            print("\(slot) pre/post AppKit active \(t.appActive)/\(a.appActive), key \(t.windowKey)/\(a.windowKey); DOM focus \(t.domFocus)/\(a.domFocus); responder \(String(describing:t.webResponder))/\(String(describing:a.webResponder)); own reopen callbacks \(t.reopenCallbacks ?? -1)/\(a.reopenCallbacks ?? -1)")
        } else { state = .unavailable }
        records[phase] = Observation(state: state, pixels: pixels)
        print("\(slot) state=\(state.rawValue) pixels=\(pixels.rawValue)")
    }
    try Data().write(to: output.appendingPathComponent("fixture-capture-complete"), options: .atomic)
    let internalComplete = output.appendingPathComponent("fixture-internal-complete")
    try await waitForFile(internalComplete, seconds: 8)
    let internalPositive: Bool
    if let snapshot = try? readImage(output.appendingPathComponent("fixture-wk-internal.png")) {
        internalPositive = try report("WK internal (after all stages)", snapshot, webBox, webMarkers).allSatisfy(\.pass)
    } else {
        internalPositive = false
    }
    let result = interpret(records, internalPositive: internalPositive)
    print("OLD_26A434_FOCUS_DIAGNOSTIC: \(result.0.rawValue) A2=\(result.1.rawValue) final_internal=\(internalPositive)")
    // Exit 0 only means an interpretable comparison, never product acceptance.
    return [.activeUnfocusedRestores,.activeFocusedBundleRestores,.wkFirstResponderRestores,.activeFocusedStillMissing].contains(result.0)
}

@available(macOS 15.0, *)
func capturePair(_ output: URL, slot: String, t: Target) async throws -> Pixels {
    func validateCG() throws {
        guard candidates(t.id).contains(where: { validate($0, for: t) }) else {
            throw Fault("target window ID/PID/bounds/layer/visibility no longer match")
        }
    }
    print("fixture identity: \(t.id)/\(t.pid); macOS \(t.systemBuild), WebKit \(t.webKitBuild)")
    print("fixture state: app active=\(t.appActive) key=\(t.windowKey) occlusionMask=\(t.windowOcclusionMask); DOM \(t.domVisibility) focus=\(t.domFocus) \(t.domWidth)x\(t.domHeight); Metal \(t.metalDevice ?? "none") completed=\(t.metalCommandCompleted)")
    var probes: [[Score]] = []
    do {
        try validateCG()
        let pending = output.appendingPathComponent("pending-target-cg-\(slot).png")
        defer { try? FileManager.default.removeItem(at: pending) }
        try run("/usr/sbin/screencapture", ["-x", "-o", "-l", String(t.id), pending.path])
        try validateCG()
        let score = try report("\(slot) CLI/WindowServer", readImage(pending), t.frame, t.markers)
        try FileManager.default.moveItem(at: pending, to: output.appendingPathComponent("fixture-external-cg-\(slot).png"))
        probes.append(score)
    } catch { print("CLI/WindowServer invalid: \(error)") }
    do {
        try validateCG()
        let windows = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = windows.windows.first(where: {
            $0.owningApplication?.processID == t.pid && $0.windowID == t.id && $0.isOnScreen
                && $0.windowLayer == 0 && abs($0.frame.minX - t.frame.x) <= 2
                && abs($0.frame.minY - t.frame.y) <= 2 && abs($0.frame.width - t.frame.w) <= 2
                && abs($0.frame.height - t.frame.h) <= 2
        }) else { throw Fault("ScreenCaptureKit did not return the exact target") }
        let config = SCStreamConfiguration()
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = Double(filter.pointPixelScale)
        guard (1...3).contains(scale) else { throw Fault("invalid SCK scale") }
        config.width = Int((t.frame.w * scale).rounded())
        config.height = Int((t.frame.h * scale).rounded())
        config.showsCursor = false; config.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try validateCG()
        let score = try report("\(slot) ScreenCaptureKit", image, t.frame, t.markers)
        try saveImage(image, output.appendingPathComponent("fixture-external-sck-\(slot).png"))
        probes.append(score)
    } catch {
        let e = error as NSError
        print("ScreenCaptureKit invalid: \(error) [\(e.domain):\(e.code)]")
    }
    return externalPixels(probes)
}

// Independent synthetic control. Manually paints scanlines, never launches AppKit or asks permissions.
func synthetic(_ w: Int, _ h: Int, _ fills: [(Rect, [Int])], transparent: Bool = false) throws -> CGImage {
    var pixels = Array(repeating: UInt8(0), count: w * h * 4)
    for i in stride(from: 3, to: pixels.count, by: 4) { pixels[i] = transparent ? 0 : 255 }
    for (r, rgb) in fills {
        for y in Int(r.y)..<Int(r.y+r.h) {
            for x in Int(r.x)..<Int(r.x+r.w) {
                let i = 4*(y*w+x)
                for k in 0..<3 { pixels[i+k] = UInt8(rgb[k]) }
            }
        }
    }
    guard let prov = CGDataProvider(data: Data(pixels) as CFData),
          let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
          let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w*4,
                              space: sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue |
                                CGBitmapInfo.byteOrder32Big.rawValue), provider: prov, decode: nil,
                              shouldInterpolate: false, intent: .defaultIntent)
    else { throw Fault("synthetic raster encoding") }
    return image
}
func selfTest() throws {
    var passes = 0
    func expect(_ name: String, _ result: Bool) throws {
        guard result else { throw Fault("FAILED \(name)") }
        passes += 1; print("PASS \(name)")
    }
    let t = Target(id: 318, pid: 451, frame: Rect(140,70,640,390), offsetX: 0, offsetY: 28, scale: 1,
                   appVisible: true, appActive: true, windowKey: true, windowOcclusionMask: 2,
                   metalDevice: "synthetic", metalCommandCompleted: true, domVisibility: "visible",
                   domFocus: true, domWidth: 600, domHeight: 180, domMarker: "CRW WK TEXT",
                   webKitBuild: "synthetic", systemBuild: "synthetic")
    // Hard-coded coordinates/colors independent of Target.markers; thin lines represent actual glyph density.
    let fills: [(Rect, [Int])] = [
        (Rect(36,80,150,58),[255,128,0]), (Rect(50,45,100,4),[255,255,255]),
        (Rect(345,68,180,72),[0,255,255]), (Rect(20,178,600,180),[20,45,100]),
        (Rect(44,200,105,62),[255,0,255]), (Rect(180,200,105,62),[0,255,0]), (Rect(48,301,125,6),[255,255,255])
    ]
    func scores(_ f: [(Rect, [Int])]) throws -> [Score] {
        try measure(synthetic(640,390,f), points: t.frame, markers: t.markers)
    }
    try expect("1x aligned software/Metal/WK markers", try scores(fills).allSatisfy(\.pass))
    let doubled = fills.map { (Rect($0.0.x*2, $0.0.y*2, $0.0.w*2, $0.0.h*2), $0.1) }
    try expect("2x Retina normalization", try measure(synthetic(1280,780,doubled), points:t.frame, markers:t.markers).allSatisfy(\.pass))
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("crw-rgba-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: temp) }
    try saveImage(synthetic(640,390,fills),temp)
    try expect("encoded PNG retains orientation/boxes", try measure(readImage(temp),points:t.frame,markers:t.markers).allSatisfy(\.pass))
    try expect("blank rejection", try scores([]).allSatisfy { !$0.pass })
    let noMetal = try scores(fills.enumerated().filter { $0.offset != 2 }.map(\.element))
    try expect("missing just Metal distinguished", noMetal.filter { !$0.pass }.map(\.name) == ["Metal opaque"])
    let noWKForeground = try scores(Array(fills.prefix(4)))
    try expect("WK background only/lost foreground", noWKForeground.filter { !$0.pass }.map(\.name) ==
        ["WebKit magenta", "WebKit green", "WebKit text"])
    let displaced = try scores(Array(fills.prefix(4)) + [(Rect(510,201,90,50),[255,0,255])])
    try expect("same color elsewhere cannot pass ROI", !displaced.first { $0.name == "WebKit magenta" }!.pass)
    let alpha = try measure(synthetic(640,390,fills,transparent:true),points:t.frame,markers:t.markers)
    try expect("transparent marker pixels rejected", alpha.allSatisfy { !$0.pass })
    do {
        _ = try measure(synthetic(640,330,[]), points:t.frame, markers:t.markers)
        throw Fault("wrong capture geometry accepted")
    } catch let e as Fault {
        try expect("wrong aspect geometry rejected", e.description.hasPrefix("capture geometry mismatch"))
    }
    func c(_ id: UInt32 = 318, _ pid: Int32 = 451, _ visible: Bool = true, _ rect: Rect = Rect(140,70,640,390)) -> Candidate {
        Candidate(id:id,pid:pid,layer:0,onScreen:visible,frame:rect)
    }
    try expect("exact ID & owner positive",validate(c(),for:t))
    try expect("wrong window ID rejected",!validate(c(319),for:t))
    try expect("wrong window owner rejected",!validate(c(318,448),for:t))
    try expect("hidden window rejected",!validate(c(318,451,false),for:t))
    try expect("same-process window-sharing indicator rejected",!validate(c(318,451,true,Rect(140,70,66,20)),for:t))
    print("PASS \(passes) fixture controls; no WindowServer capture attempted")
}

@main struct Main {
    @MainActor static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args == ["--self-test"] { try selfTest(); try stateTests(); try lsAdapterTests(); try lsIntegrationTests(); return }
            guard ownCI() else { throw Fault("STOP: only the exact hosted old-build LaunchServices diagnostic is allowed") }
            if args == ["--preflight"] {
                _ = try verifiedSession()
                guard CGPreflightScreenCaptureAccess() else { throw Fault("STOP: no known read-only capture permission; no app launched") }
                print("Preflight PASS: matched own nonroot console UID, WindowServer login/on-console, Aqua domain and capture permission; no GUI launched")
                return
            }
            setlinebuf(stdout)
            if args.count == 3 && args[0] == "--launch-inactive" {
                try await initialLaunch(bundlePath:args[1],output:URL(fileURLWithPath:args[2],isDirectory:true))
                return
            }
            if args.count == 2 && args[0] == "--stop-owned" {
                stopOwned(URL(fileURLWithPath:args[1],isDirectory:true)); return
            }
            guard args.count == 2 else { throw Fault("invalid arguments") }
            let out = URL(fileURLWithPath:args[1],isDirectory:true)
            if args[0] == "--serve" {
                _ = try verifiedSession()
                let bundle = try exactBundle(Bundle.main.bundleURL.resolvingSymlinksInPath().path)
                guard bundle.path==Bundle.main.bundleURL.resolvingSymlinksInPath().path else { throw GateFault() }
                let app = NSApplication.shared
                let policyBefore=app.activationPolicy()
                let request = policyBefore == .regular ? nil : app.setActivationPolicy(.regular)
                let policyAfter=app.activationPolicy()
                let report=AppPolicyReceipt(fixturePID:getpid(), before:Int(policyBefore.rawValue),
                    after:Int(policyAfter.rawValue),requestReturned:request)
                try JSONEncoder().encode(report).write(to:out.appendingPathComponent("fixture-app-policy.json"),options:.atomic)
                guard policyAfter == .regular, request != false else { throw Fault("STOP: regular policy not positively confirmed") }
                let fixture = Fixture(output:out); app.delegate=fixture
                withExtendedLifetime(fixture) { app.run() }
            } else if args[0] == "--capture" {
                _ = try verifiedSession()
                let launch = try readReceipt(out)
                guard (try? exactBundle(launch.identity.bundlePath)) != nil else { throw GateFault() }
                guard let existing=NSRunningApplication(processIdentifier:launch.identity.pid),
                      identity(existing)==launch.identity
                else { throw Fault("STOP: launch receipt PID/executable no longer exact") }
                if try await !capture(out,owner:launch.identity.pid) { exit(2) }
            } else { throw Fault("invalid arguments") }
        } catch {
            fputs("\(error)\n", stderr); exit(1)
        }
    }
}

