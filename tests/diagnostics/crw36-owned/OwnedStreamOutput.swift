import Foundation
import CoreMedia
import ScreenCaptureKit
import Darwin

final class OwnedStreamOutput:NSObject, SCStreamOutput, @unchecked Sendable {
    let queue=DispatchQueue(label:"crw.owned-window.frame-output",qos:.userInitiated)
    private let lock=NSLock()
    private var gate=FrameGate()
    private weak var expected: SCStream?
    private let w,h:Int
    private let layout:FixedLayout
    init(width:Int,height:Int,layout:FixedLayout) {
        w=width;h=height;self.layout=layout
    }
    func bind(_ stream:SCStream) { lock.lock();defer{lock.unlock()};expected=stream }
    func arm(_ c:Challenge) { lock.lock();defer{lock.unlock()};gate.arm(c) }
    func disarm() { lock.lock();defer{lock.unlock()};gate.disarm() }
    func beginStop() { lock.lock();defer{lock.unlock()};gate.beginStop() }
    func fenceStop(at tick:UInt64) { lock.lock();defer{lock.unlock()};gate.fenceStop(at:tick) }
    func take() throws -> ObservedFrame? { lock.lock();defer{lock.unlock()};return try gate.take() }
    func countsAfterDrain() throws -> [Int] {
        queue.sync {}
        lock.lock();defer{lock.unlock()}
        try gate.requireCleanStop()
        return [gate.callbacks,gate.complete,gate.matched]
    }

    func stream(_ stream:SCStream,didOutputSampleBuffer buffer:CMSampleBuffer,of type:SCStreamOutputType) {
        let actualCallback=mach_absolute_time()
        lock.lock()
        let allowed=gate.receive(foreign:expected !== stream || type != .screen)
        lock.unlock()
        guard allowed else{return}
        // Filter only public framework states. Idle/initial/stop statuses cannot
        // become evidence and no corresponding raster is accessed.
        guard let state=readState(buffer) else { record(.streamProtocol); return }
        if state == .idle { return }
        if state == .started || state == .stopped {
            lock.lock();if state == .started {gate.frameStarted()} else {gate.frameStopped()};lock.unlock()
            return
        }
        guard state == .complete else {record(.invalidStreamFrame);return}
        do {
            let (tick,score)=try scoreStreamTimed(buffer,expectedW:w,expectedH:h,layout:layout)
            let m=Witness(tick:tick,finalNativePhase:score.phase ?? Int.min,nativeNonce:score.nonce ?? -1,
                          nativeAndMetalControls:score.nativeAndMetal,webBackdrop:score.backdrop,foreground:score.foreground)
            lock.lock(); gate.frame(.init(witness:m,callbackAt:actualCallback,counts:score.counts,foregroundProof:score.proof));lock.unlock()
        } catch { record(.invalidStreamFrame) }
    }
    private func record(_ f:ScalarFault) { lock.lock(); defer{lock.unlock()};gate.fail(f) }
}
