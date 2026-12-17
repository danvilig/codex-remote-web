import AppKit
import CoreGraphics
import Darwin
import Foundation
import ScreenCaptureKit
import WebKit

// Independent from AppKit/main-task cancellation; fires even if a single
// public framework async operation stalls. Captures are owned by this sole
// fixture process; hard termination cannot keep any external helper alive.
final class OwnProcessWatchdog {
    private let timer:DispatchSourceTimer
    init(seconds:Int,status:Int32) {
        timer=DispatchSource.makeTimerSource(queue:DispatchQueue(label:"crw.owned-window.hard-timeout"))
        timer.setEventHandler { _exit(status) }
        timer.schedule(deadline:.now()+Double(seconds),leeway:.milliseconds(10))
        timer.resume()
    }
    func cancel() { timer.cancel() }
    deinit { timer.cancel() }
}
struct ScalarReceipt:Codable {
    let verdict:String
    let systemBuild:String
    let kitBuild:String
    let ownWindowID:CGWindowID
    let ownPID:Int32
    let width,height:Int
    let samples:[SampleReceipt]
    let callbacks,complete,challenged:Int
    let internalPaint:Bool
    let streamAttempt,streamStart,streamStop,streamDrained:UInt64
    let processStart,reportTick:UInt64
    let a0Ready,a1Ready,internalStart,internalChecked:UInt64
    let timeNumer,timeDenom:UInt32
    let layoutDX,layoutDY:Double
}
struct SampleReceipt:Codable {
    let label:String
    let issuedTick,readTick,callbackTick,checkedTick:UInt64
    let epoch,nonce:Int
    let positiveNative,positiveBackdrop:Bool
    let foreground:String
    let rois:[Count]
    let foregroundProof:ForegroundProof?
    init(_ label:String,_ frame:ObservedFrame,issued:UInt64,checked:UInt64) {
        self.label=label;issuedTick=issued;readTick=frame.witness.tick;callbackTick=frame.callbackAt;checkedTick=checked
        epoch=frame.witness.finalNativePhase;nonce=frame.witness.nativeNonce
        positiveNative=frame.witness.nativeAndMetalControls;positiveBackdrop=frame.witness.webBackdrop
        foreground=frame.witness.foreground.rawValue;rois=frame.counts;foregroundProof=frame.foregroundProof
    }
}

@MainActor
final class OwnedLifecycle {
    let stream:SCStream
    let output:OwnedStreamOutput
    private(set) var attemptedStart=false
    private var attemptedStop=false
    private var outputAdded=false
    private var watchdog:OwnProcessWatchdog?
    init(filter:SCContentFilter,config:SCStreamConfiguration,width:Int,height:Int,layout:FixedLayout) {
        stream=SCStream(filter:filter,configuration:config,delegate:nil)
        output=OwnedStreamOutput(width:width,height:height,layout:layout)
        output.bind(stream)
    }
    func start() async throws -> (UInt64,UInt64) {
        guard !attemptedStart,!attemptedStop,!outputAdded else {throw ScalarFault.lifecycle}
        let attemptedAt=mach_absolute_time()
        watchdog=OwnProcessWatchdog(seconds:12,status:73)
        try stream.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.queue)
        outputAdded=true;attemptedStart=true
        try await stream.startCapture()
        return (attemptedAt,mach_absolute_time())
    }
    func stop() async throws -> (UInt64,UInt64,[Int]) {
        guard attemptedStart,!attemptedStop,outputAdded else {throw ScalarFault.lifecycle}
        attemptedStop=true;output.beginStop()
        try await stream.stopCapture()
        let tick=mach_absolute_time()
        output.fenceStop(at:tick)
        try stream.removeStreamOutput(output,type:.screen)
        outputAdded=false
        let counts=try output.countsAfterDrain()
        let drained=mach_absolute_time()
        watchdog?.cancel();watchdog=nil
        return (tick,drained,counts)
    }
    func abort() async {
        if attemptedStart && !attemptedStop {
            _ = try? await stop()
        }
        // No second stop attempt, no refilter or extra capture on failure.
        // The caller terminates this only process immediately on failure.
    }
}

@MainActor
final class HostedRunner {
    let facts:RunFacts
    let fixture=OwnedFixture()
    let processStart:UInt64
    let trace:OwnedStageTrace
    init(facts:RunFacts,processStart:UInt64,trace:OwnedStageTrace) {self.facts=facts;self.processStart=processStart;self.trace=trace}

    func run() async throws -> ScalarReceipt {
        defer {fixture.close()}
        try fixture.show()
        let target=try await fixture.awaitInitialFocus()
        // Public redacted current-process view only. Select our exact own
        // window number first, never inspect/log any unrelated window details,
        // never fall back to the general enumeration, display or another ID.
        let view=try await SCShareableContent.currentProcess
        guard let window=view.windows.first(where:{$0.windowID==target.native.id}),
              fixture.validateNative(target) else {throw ScalarFault.identity}
        let (filter,cfg,width,height)=try exactOwnedWindowCapture(window:window,ownPID:getpid(),
                              ownWindowID:target.native.id,ownBounds:target.native.frame,
                              beforeAndAfterRecorder:{_ in fixture.validateNative(target)})
        guard Double(width)/640 == target.native.scale else {throw ScalarFault.identity}
        let layout=try FixedLayout(dx:target.native.offset.x,dy:target.native.offset.y)
        trace.mark(.ownFilterReady)
        var receipts:[SampleReceipt]=[]
        let (pre,preRead)=try await off(phase:-1,target:target,layout:layout,filter:filter,cfg:cfg)
        receipts.append(.init("A0",preRead,issued:pre.requestAt,checked:pre.endedAt))
        // No stream is even constructed if the exact baseline loss does not
        // reproduce with qualified controls. Not a product acceptance result.
        guard pre.witness.foreground == .absent else {
            return receipt(.inconclusive,target,width,height,layout,receipts,[0,0,0],false,pre.readyAt,0,0,0,0,0)
        }
        trace.mark(.baselineQualified)
        let owner=OwnedLifecycle(filter:filter,config:cfg,width:width,height:height,layout:layout)
        let attempted,started,stopped,drained:UInt64
        let counted:[Int]
        var phases:[ThreePhase]=[]
        var partialEvidence=false
        do {
            (attempted,started)=try await owner.start()
            trace.mark(.streamStarted)
            for epoch in 0...2 {
                try await fixture.require(target)
                let ready=mach_absolute_time()
                owner.output.arm(.init(epoch:epoch,nonce:0,issuedAt:ready))
                fixture.surface.setPhase(epoch);fixture.surface.displayIfNeeded()
                let before=try await frame(owner.output)
                try await fixture.require(target)
                receipts.append(.init("B\(epoch)-stream-before",before,issued:ready,checked:mach_absolute_time()))
                if before.witness.foreground == .ambiguous {partialEvidence=true;break}
                let (request,shot)=try await oneShot(filter,cfg,layout,epoch:epoch)
                try await fixture.require(target)
                receipts.append(.init("B\(epoch)-one-shot",shot,issued:request,checked:mach_absolute_time()))
                if shot.witness.foreground == .ambiguous {partialEvidence=true;break}
                let pulseAt=mach_absolute_time()
                owner.output.arm(.init(epoch:epoch,nonce:1,issuedAt:pulseAt))
                fixture.surface.pulse();fixture.surface.displayIfNeeded()
                let after=try await frame(owner.output)
                try await fixture.require(target)
                receipts.append(.init("B\(epoch)-stream-after",after,issued:pulseAt,checked:mach_absolute_time()))
                if after.witness.foreground == .ambiguous {partialEvidence=true;break}
                phases.append(.init(epoch:epoch,readyAt:ready,endedAt:mach_absolute_time(),
                   identicalTargetVisibleBeforeAfter:true,before:before.witness,oneShotRequestAt:request,
                   oneShot:shot.witness,afterPulseAt:pulseAt,after:after.witness))
            }
            trace.mark(.stopRequested)
            (stopped,drained,counted)=try await owner.stop()
            trace.mark(.streamDrained)
        } catch {
            await owner.abort()
            throw error
        }
        // Preserve the exact disputed scalar evidence with a clean stop, but
        // do not proceed to more frames/reversal when one arm is unqualified.
        if partialEvidence {
            return receipt(.inconclusive,target,width,height,layout,receipts,counted,false,pre.readyAt,0,attempted,started,stopped,drained)
        }
        // Must stop and drain the one exact stream before the reversal. The
        // object remains owner-scoped but no stream output is registered.
        let (post,postRead)=try await off(phase:3,target:target,layout:layout,filter:filter,cfg:cfg)
        receipts.append(.init("A1",postRead,issued:post.requestAt,checked:post.endedAt))
        trace.mark(.reversalChecked)
        if post.witness.foreground == .ambiguous {
            return receipt(.inconclusive,target,width,height,layout,receipts,counted,false,pre.readyAt,post.readyAt,attempted,started,stopped,drained)
        }
        try await fixture.require(target)
        let internalStart=mach_absolute_time()
        let internalPositive=try await fixture.proveWKPaint()
        try await fixture.require(target)
        let internalChecked=mach_absolute_time()
        trace.mark(.internalChecked)
        let controls=TemporalControls(beforeStarting:pre,startAcknowledgedAt:started,
                     stopAcknowledgedAt:stopped,afterStopping:post)
        let result=decide(phases,controls:controls,independentlyPaintedOwnWebView:internalPositive)
        return receipt(result,target,width,height,layout,receipts,counted,internalPositive,pre.readyAt,post.readyAt,attempted,started,stopped,drained,internalStart,internalChecked)
    }
    private func receipt(_ verdict:Verdict,_ target:ExactTarget,_ w:Int,_ h:Int,_ layout:FixedLayout,
                         _ r:[SampleReceipt],_ counts:[Int],_ internalPositive:Bool,_ ready0:UInt64,_ ready1:UInt64,
                         _ attempt:UInt64,_ start:UInt64,_ stop:UInt64,_ drain:UInt64,
                         _ internalStart:UInt64=0,_ internalChecked:UInt64=0) -> ScalarReceipt {
        var timebase=mach_timebase_info_data_t()
        _=mach_timebase_info(&timebase) // Any unavailable or zero timebase fails wrapper admission.
        return ScalarReceipt(verdict:verdict.rawValue,systemBuild:facts.systemBuild,kitBuild:facts.kitBuild,
          ownWindowID:target.native.id,ownPID:getpid(),width:w,height:h,samples:r,
          callbacks:counts[0],complete:counts[1],challenged:counts[2],internalPaint:internalPositive,
          streamAttempt:attempt,streamStart:start,streamStop:stop,streamDrained:drain,
          processStart:processStart,reportTick:mach_absolute_time(),a0Ready:ready0,a1Ready:ready1,
          internalStart:internalStart,internalChecked:internalChecked,
          timeNumer:timebase.numer,timeDenom:timebase.denom,layoutDX:layout.dx,layoutDY:layout.dy)
    }
    private func frame(_ output:OwnedStreamOutput) async throws -> ObservedFrame {
        let clock=ContinuousClock(),deadline=clock.now.advanced(by:.milliseconds(1100))
        while clock.now<deadline {
            if let r=try output.take() {return r}
            try await Task.sleep(for:.milliseconds(12))
        }
        throw ScalarFault.phaseTimeout
    }
    private func oneShot(_ filter:SCContentFilter,_ config:SCStreamConfiguration,_ layout:FixedLayout,
                         epoch:Int) async throws -> (UInt64,ObservedFrame) {
        let requested=mach_absolute_time()
        let image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        let callback=mach_absolute_time()
        let s=try scoreOneShot(image,layout:layout)
        guard s.phase==epoch,s.nonce==0 else {throw ScalarFault.invalidStreamFrame}
        // Keep even an ambiguous artwork proof only as scalar evidence. No
        // extra reader is called after an ineligible result.
        return (requested,.init(witness:Witness(tick:callback,finalNativePhase:epoch,nativeNonce:0,
                    nativeAndMetalControls:s.nativeAndMetal,webBackdrop:s.backdrop,foreground:s.foreground),
                    callbackAt:callback,counts:s.counts,foregroundProof:s.proof))
    }
    private func off(phase:Int,target:ExactTarget,layout:FixedLayout,
                     filter:SCContentFilter,cfg:SCStreamConfiguration) async throws -> (NoStreamControl,ObservedFrame) {
        try await fixture.require(target)
        let ready=mach_absolute_time()
        fixture.surface.setPhase(phase);fixture.surface.displayIfNeeded()
        // Fixed settling latency for both no-stream reads, not a retry or a
        // substitute for the exact epoch and nonce decoded from the pixels.
        try await Task.sleep(for:.milliseconds(100))
        try await fixture.require(target)
        let (request,s)=try await oneShot(filter,cfg,layout,epoch:phase)
        try await fixture.require(target)
        return (.init(epoch:phase,readyAt:ready,requestAt:request,witness:s.witness,endedAt:mach_absolute_time(),
                  identicalTargetVisibleBeforeAfter:true,streamAbsentVerified:true),s)
    }
}
