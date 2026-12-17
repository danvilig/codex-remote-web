import AppKit
import CoreGraphics
import ScreenCaptureKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let html = output.appendingPathComponent("safari-control.html")
let screenshot = output.appendingPathComponent("safari-window.png")
try """
<!doctype html><meta charset="utf-8"><title>Safari capture control</title>
<body style="background:#145bd7;color:white;font:32px system-ui">
Safari capture control <input value="Native test">
<div style="display:flex;gap:16px;margin:16px">
<div style="width:120px;height:120px;background:#ff00ff"></div>
<div style="width:120px;height:120px;background:#00ff00"></div>
</div>
""".write(to: html, atomically: true, encoding: .utf8)

func run(_ executable: String, _ arguments: [String]) throws -> Int32 {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: executable)
    child.arguments = arguments
    try child.run()
    child.waitUntilExit()
    return child.terminationStatus
}

func markerPixels(_ image: CGImage) throws -> (magenta: Int, green: Int) {
    let width = image.width, height = image.height
    // Compare the same sRGB bytes for screenshot PNGs and ScreenCaptureKit
    // images. NSBitmapImageRep.colorAt can reinterpret sRGB values as calibrated RGB.
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo),
          let pixels = bitmap.data?.assumingMemoryBound(to: UInt8.self) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    var magenta = 0, green = 0
    for y in stride(from: 0, to: height, by: 4) {
        for x in stride(from: 0, to: width, by: 4) {
            let offset = 4 * (y * width + x)
            let (r, g, b) = (pixels[offset], pixels[offset + 1], pixels[offset + 2])
            // 217/255 > 0.85 and 38/255 < 0.15.
            if r >= 217 && g <= 38 && b >= 217 { magenta += 1 }
            if r <= 38 && g >= 217 && b <= 38 { green += 1 }
        }
    }
    return (magenta, green)
}

let launchStatus = try run("/usr/bin/open", ["-a", "Safari", html.path])
guard launchStatus == 0 else { fatalError("Safari launch failed: \(launchStatus)") }
let display = CGMainDisplayID()
print("Display \(display): \(CGDisplayPixelsWide(display))x\(CGDisplayPixelsHigh(display)); capture helper PID \(getpid()), parent PID \(getppid()); CoreGraphics preflight: \(CGPreflightScreenCaptureAccess())")

var passed = false
var lastSafariWindow: (id: CGWindowID, owner: pid_t)?
for attempt in 1...12 {
    try await Task.sleep(for: .seconds(1))
    let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").map(\.processIdentifier))
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let target = windows.first { window in
        guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
              window[kCGWindowLayer as String] as? Int == 0,
              let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
        return (bounds["Width"] ?? 0) >= 300 && (bounds["Height"] ?? 0) >= 200
    }
    guard let id = target?[kCGWindowNumber as String] as? CGWindowID,
          let owner = target?[kCGWindowOwnerPID as String] as? pid_t else {
        print("Attempt \(attempt): no visible Safari window; Safari pids: \(pids)")
        continue
    }
    lastSafariWindow = (id, owner)
    let status = try run("/usr/sbin/screencapture", ["-x", "-o", "-l", String(id), screenshot.path])
    guard status == 0, let data = try? Data(contentsOf: screenshot), let image = NSBitmapImageRep(data: data)?.cgImage else {
        print("Attempt \(attempt): Safari window \(id) (owner PID \(owner)) capture failed (status \(status))")
        continue
    }
    let pixels = try markerPixels(image)
    print("Attempt \(attempt): Safari window \(id) (owner PID \(owner)), \(image.width)x\(image.height), magenta: \(pixels.magenta), green: \(pixels.green)")
    if pixels.magenta >= 100 && pixels.green >= 100 { passed = true; break }
}
// This is a comparison of two system capture paths for the same external
// window. Do not request new permissions or use the result to excuse failure.
func compareScreenCaptureKit(_ target: (id: CGWindowID, owner: pid_t)?) async {
    guard let target else { print("ScreenCaptureKit: no matching external window to compare"); return }
    guard CGPreflightScreenCaptureAccess() else {
        print("ScreenCaptureKit: helper preflight denied; not requesting permission")
        return
    }
    var phase = "list windows"
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: {
            $0.windowID == target.id && $0.owningApplication?.processID == target.owner
        }) else {
            print("ScreenCaptureKit: Safari window \(target.id) (owner PID \(target.owner)) not returned")
            return
        }
        phase = "capture image"
        let config = SCStreamConfiguration()
        config.width = max(1, Int(window.frame.width))
        config.height = max(1, Int(window.frame.height))
        config.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        phase = "write evidence"
        let bitmap = NSBitmapImageRep(cgImage: image)
        if let png = bitmap.representation(using: .png, properties: [:]) {
            try png.write(to: output.appendingPathComponent("safari-window-sck.png"), options: .atomic)
        }
        let pixels = try markerPixels(image)
        print("ScreenCaptureKit: Safari window \(target.id) (owner PID \(target.owner)), \(image.width)x\(image.height), magenta: \(pixels.magenta), green: \(pixels.green)")
    } catch {
        let failure = error as NSError
        let isScreenCaptureError = failure.domain == SCStreamError.errorDomain
        let userDeclined = isScreenCaptureError && failure.code == SCStreamError.Code.userDeclined.rawValue
        let missingEntitlements = isScreenCaptureError && failure.code == SCStreamError.Code.missingEntitlements.rawValue
        print("ScreenCaptureKit: \(phase) failed, domain=\(failure.domain) code=\(failure.code) userDeclined=\(userDeclined) missingEntitlements=\(missingEntitlements)")
    }
}

if !passed {
    await compareScreenCaptureKit(lastSafariWindow)
    FileHandle.standardError.write(Data("screencapture did not contain both Safari fixture colors.\n".utf8))
    exit(1)
}
