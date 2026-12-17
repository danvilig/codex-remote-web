import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo
import ScreenCaptureKit

// Compile-only candidate adapter; it never enumerates existing desktop apps. A future explicitly
// authorized isolated fixture may pass a single public own-window token that it already validated.
enum StreamCandidateError: Error, Equatable { case targetMismatch, invalidGeometry, missingEvidence, badBuffer }

@available(macOS 15.0, *)
func exactOwnedWindowCapture(window: SCWindow, ownPID: pid_t, ownWindowID: CGWindowID,
                            ownBounds: CGRect, beforeAndAfterRecorder: (SCWindow) -> Bool) throws -> (SCContentFilter, SCStreamConfiguration, Int, Int) {
    guard ownPID == getpid(), ownWindowID != 0, window.windowID == ownWindowID,
          window.owningApplication?.processID == ownPID, window.windowLayer == 0,
          window.isOnScreen, beforeAndAfterRecorder(window) else { throw StreamCandidateError.targetMismatch }
    let f=window.frame, one=ownBounds
    guard [f.minX, f.minY, f.width, f.height, one.minX, one.minY, one.width, one.height].allSatisfy(\.isFinite),
          abs(f.minX-one.minX) <= 1, abs(f.minY-one.minY) <= 1,
          abs(f.width-one.width) <= 1, abs(f.height-one.height) <= 1,
          one.width == 640, one.height == 392 else { throw StreamCandidateError.invalidGeometry }
    let filter=SCContentFilter(desktopIndependentWindow: window)
    let scale=Double(filter.pointPixelScale)
    guard [1.0, 2.0].contains(scale) else { throw StreamCandidateError.invalidGeometry }
    let cfg=SCStreamConfiguration()
    cfg.width=Int(one.width * scale); cfg.height=Int(one.height * scale)
    cfg.minimumFrameInterval=CMTime(value:1,timescale:12); cfg.queueDepth=3
    cfg.pixelFormat=kCVPixelFormatType_32BGRA
    cfg.colorSpaceName=CGColorSpace.sRGB; cfg.captureDynamicRange = .SDR
    cfg.preservesAspectRatio=true; cfg.scalesToFit=false
    cfg.showsCursor=false; cfg.ignoreShadowsSingleWindow=true; cfg.capturesAudio=false
    cfg.captureMicrophone=false
    return (filter,cfg,cfg.width,cfg.height)
}

struct QualifiedFrame {
    let tick: UInt64
    let contentPoints: CGRect
    let scale: Double
    let buffer: CVPixelBuffer // synchronous caller scores/discards; no retention or serialization
}

// SCK exports the event time as an integer NSNumber. Do not use lossy
// boolean, signed-wrap, or fractional NSNumber conversions as clock evidence.
private func exactUnsigned(_ value: Any?) -> UInt64? {
    guard let n=value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
          ["c","C","s","S","i","I","l","L","q","Q"].contains(String(cString:n.objCType)),
          n.compare(NSNumber(value:0)) != .orderedAscending else { return nil }
    return n.uint64Value
}

func readState(_ sample:CMSampleBuffer) -> SCFrameStatus? {
    guard sample.isValid,
          let packets=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
          packets.count==1,let raw=exactUnsigned(packets[0][.status]),raw<=UInt64(Int.max)
    else {return nil}
    return SCFrameStatus(rawValue:Int(raw))
}

private func exactScale(_ value: Any?) -> Double? {
    guard let n=value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
          n.doubleValue.isFinite else { return nil }
    return n.doubleValue
}

@available(macOS 15.0, *)
func qualifyOwnFrame(_ sample: CMSampleBuffer, expectedW: Int, expectedH: Int) throws -> QualifiedFrame {
    guard (expectedW == 640 && expectedH == 392) || (expectedW == 1280 && expectedH == 784),
          sample.isValid, CMSampleBufferDataIsReady(sample),
          CMSampleBufferGetNumSamples(sample) == 1,
          let packets=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
          packets.count == 1, let packet=packets.first,
          exactUnsigned(packet[.status]) == UInt64(SCFrameStatus.complete.rawValue),
          let stamp=exactUnsigned(packet[.displayTime]), stamp > 0,
          let declared=packet[.contentRect] as? [String:Any],
          let box=CGRect(dictionaryRepresentation:declared as CFDictionary),
          let scale=exactScale(packet[.scaleFactor]),
          let contentScale=exactScale(packet[.contentScale]) else { throw StreamCandidateError.missingEvidence }
    // SDK documents surface points (not pixels) for contentRect. Only admit a
    // full-window 640x392 viewport with no padding/offset/resize. Do not loosen
    // this if actual runner metadata differs: label its test inconclusive.
    guard scale == Double(expectedW)/640, contentScale == 1,
          box.origin == .zero, box.size == CGSize(width:640,height:392) else { throw StreamCandidateError.invalidGeometry }
    guard let buffer=CMSampleBufferGetImageBuffer(sample),
          !CVPixelBufferIsPlanar(buffer),
          CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
          CVPixelBufferGetWidth(buffer) == expectedW, CVPixelBufferGetHeight(buffer) == expectedH,
          CVPixelBufferGetBytesPerRow(buffer) >= expectedW * 4 else { throw StreamCandidateError.badBuffer }
    return QualifiedFrame(tick:stamp,contentPoints:box,scale:scale,buffer:buffer)
}
