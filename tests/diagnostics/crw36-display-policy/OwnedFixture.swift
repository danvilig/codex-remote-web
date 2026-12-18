import AppKit
import CoreGraphics
import Metal
import QuartzCore
import ScreenCaptureKit
import WebKit

@MainActor
final class NativeChallengeSurface:NSView {
    override var isFlipped:Bool { true }
    override var isOpaque:Bool { true }
    private var epoch = -1
    private var nonce = 0
    private let phaseRect=CGRect(x:217,y:67,width:14,height:18)
    private let nonceRect=CGRect(x:241,y:67,width:14,height:18)
    func setPhase(_ value:Int) {
        precondition((-1...3).contains(value))
        epoch=value; nonce=0
        setNeedsDisplay(phaseRect.union(nonceRect))
    }
    func pulse() { precondition(nonce==0); nonce=1; setNeedsDisplay(nonceRect) }
    override func draw(_ dirtyRect:NSRect) {
        NSColor(srgbRed:0.11,green:0.14,blue:0.18,alpha:1).setFill()
        bounds.fill()
        NSColor(srgbRed:1,green:128/255.0,blue:0,alpha:1).setFill()
        CGRect(x:36,y:52,width:150,height:58).fill()
        fill(phaseRect,FixedLayout.phasePalette[epoch+1])
        fill(nonceRect,FixedLayout.noncePalette[nonce])
    }
    private func fill(_ rect:CGRect,_ color:RGB) {
        NSColor(srgbRed:Double(color.r)/255,green:Double(color.g)/255,blue:Double(color.b)/255,alpha:1).setFill()
        rect.fill()
    }
}

struct NativeObservation:Equatable {
    let id: CGWindowID
    let frame:CGRect
    let offset:CGPoint
    let scale:CGFloat
    let focusChanges:Int
}
struct ExactTarget:Equatable {
    let native:NativeObservation
    let domFocusChanges:Int
    let markerRect:[Double]
}

// All views belong to the same ordinary process and are constructed only after
// hosted entry permission. Navigation is in-memory deterministic artwork.
@MainActor
final class OwnedFixture:NSObject,WKNavigationDelegate {
    let surface=NativeChallengeSurface(frame:CGRect(x:0,y:0,width:640,height:360))
    let window=NSWindow(contentRect:CGRect(x:130,y:140,width:640,height:360),
                        styleMask:[.titled,.closable],backing:.buffered,defer:false)
    let web:WKWebView
    private let gpu=MTLCreateSystemDefaultDevice()
    private var commandQueue:MTLCommandQueue?
    private let metal=CAMetalLayer()
    private var metalComplete=false
    private var navigationComplete=false
    private var focusChanges=0
    private static let webBounds=CGRect(x:20,y:150,width:600,height:180)
    private static let html="""
    <!doctype html><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
    <style>
    body{margin:0;background:#142d64;color:white;font:bold 32px monospace}
    i,b,span{position:absolute} i,b{top:22px;width:105px;height:62px}
    i{left:24px;background:#f0f} b{left:160px;background:#0f0}
    span{left:24px;top:110px}
    </style><i></i><b></b><span id="marker">CRW WK TEXT</span>
    <script>window.fixtureFocusEpoch=0; for (const e of ['focus','blur']) addEventListener(e,()=>window.fixtureFocusEpoch++,true);</script>
    """
    override init() {
        let wc=WKWebViewConfiguration()
        wc.websiteDataStore = .nonPersistent()
        web=WKWebView(frame:Self.webBounds,configuration:wc)
        super.init()
    }
    func show() throws {
        guard let gpu, let cq=gpu.makeCommandQueue() else {throw ScalarFault.probe}
        commandQueue=cq
        for name in [NSApplication.didBecomeActiveNotification,NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self,selector:#selector(changed(_:)),name:name,object:NSApp)
        }
        for name in [NSWindow.didBecomeKeyNotification,NSWindow.didResignKeyNotification,
                     NSWindow.didMoveNotification,NSWindow.didResizeNotification,
                     NSWindow.didChangeOcclusionStateNotification,NSWindow.didChangeBackingPropertiesNotification] {
            NotificationCenter.default.addObserver(self,selector:#selector(changed(_:)),name:name,object:window)
        }
        surface.wantsLayer=true;surface.canDrawSubviewsIntoLayer=true
        let label=NSTextField(labelWithString:"CRW APPKIT")
        label.frame=CGRect(x:36,y:12,width:210,height:30)
        label.font = .monospacedSystemFont(ofSize:24,weight:.bold);label.textColor = .white
        surface.addSubview(label)
        let pane=NSView(frame:CGRect(x:345,y:40,width:180,height:72))
        pane.wantsLayer=true
        metal.device=gpu;metal.pixelFormat = .bgra8Unorm_srgb
        metal.colorspace=CGColorSpace(name:CGColorSpace.sRGB)
        metal.isOpaque=true;metal.frame=pane.bounds;metal.allowsNextDrawableTimeout=true
        pane.layer?.addSublayer(metal);surface.addSubview(pane)
        // Same neutral, implicitly backed AppKit wrapper shape as the old probe;
        // there is no layer-host intervention in this experiment.
        let container=NSView(frame:CGRect(x:12,y:132,width:616,height:206))
        container.wantsLayer=false
        surface.addSubview(container)
        web.frame=CGRect(x:8,y:8,width:600,height:180)
        // A plain NSView uses bottom-left coordinates: relative y=8 puts the WK
        // artwork at flipped content y=150, matching the frozen 600×180 viewport.
        web.navigationDelegate=self;container.addSubview(web)
        window.isReleasedWhenClosed=false;window.colorSpace = .sRGB
        window.title="CRW OWNED SYNTHETIC WINDOW";window.contentView=surface
        guard NSApp.activationPolicy() == .regular else {throw ScalarFault.identity}
        window.makeKeyAndOrderFront(nil); NSApp.activate()
        let sf=window.backingScaleFactor
        metal.drawableSize=CGSize(width:pane.bounds.width*sf,height:pane.bounds.height*sf)
        guard let d=metal.nextDrawable(),let cb=cq.makeCommandBuffer() else {throw ScalarFault.probe}
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=d.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor=MTLClearColorMake(0,1,1,1)
        guard let encoder=cb.makeRenderCommandEncoder(descriptor:pass) else {throw ScalarFault.probe}
        encoder.endEncoding();cb.present(d)
        cb.addCompletedHandler { [weak self] b in
            let completed=b.status == .completed
            DispatchQueue.main.async { self?.metalComplete=completed }
        };cb.commit()
        web.loadHTMLString(Self.html,baseURL:nil)
    }
    @objc private func changed(_ n:Notification) { focusChanges+=1 }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        if webView === web {navigationComplete=true}
    }
    func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,
                 decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        decisionHandler(webView === web && navigationAction.request.url?.absoluteString=="about:blank" ? .allow:.cancel)
    }
    func close() {
        NotificationCenter.default.removeObserver(self)
        web.navigationDelegate=nil;web.stopLoading();window.orderOut(nil);window.close()
    }
    func awaitInitialFocus(onFailure: (String) -> Void = { _ in }) async throws -> ExactTarget {
        let clock=ContinuousClock(),deadline=clock.now.advanced(by:.seconds(5))
        while clock.now<deadline && !(navigationComplete && metalComplete && NSApp.isActive && window.isKeyWindow) {
            try await Task.sleep(for:.milliseconds(20))
        }
        // Same predicate; distinguish simultaneous missing signals without logging their contents.
        let missing = (navigationComplete ? 0 : 1) | (metalComplete ? 0 : 2) |
            (NSApp.isActive ? 0 : 4) | (window.isKeyWindow ? 0 : 8)
        guard missing == 0 else { onFailure("fixtureInitialMissing_\(missing)"); throw ScalarFault.probe }
        guard window.makeFirstResponder(web) else { onFailure("fixtureResponderRejected"); throw ScalarFault.probe }
        // No reactivation or workaround after initial state. Poll on readiness
        // only before A0, then every target read must agree exactly.
        onFailure("fixtureNoFinalReadback")
        while clock.now<deadline {
            if let target=try? await observed(onFailure: onFailure) {return target}
            try await Task.sleep(for:.milliseconds(25))
        }
        throw ScalarFault.stateChanged
    }
    private func native(onFailure: (String) -> Void = { _ in }) throws -> NativeObservation {
        let n=window.windowNumber
        guard n>0,n<=Int(UInt32.max),NSApp.isActive,NSApp.keyWindow===window,
              window.isKeyWindow,window.occlusionState.contains(.visible),
              window.isVisible,!window.isMiniaturized,metalComplete,navigationComplete,
              NSApp.windows.filter(\.isVisible).count==1,
              let v=window.firstResponder as? NSView,v===web || v.isDescendant(of:web)
        else { onFailure("fixtureNativeWindow"); throw ScalarFault.identity }
        let id=UInt32(n)
        // Ask only for the single exact number; don't list other windows.
        guard let list=CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]],list.count==1,
              let p=list.first,
              (p[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id,
              (p[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid(),
              (p[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
              (p[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
              let rect=p[kCGWindowBounds as String] as? [String:Any],
              let frame=CGRect(dictionaryRepresentation:rect as CFDictionary),
              frame.size==CGSize(width:640,height:392)
        else { onFailure("fixtureWindowIdentity"); throw ScalarFault.identity }
        let content=window.contentRect(forFrameRect:window.frame)
        let offset=CGPoint(x:content.minX-window.frame.minX,y:window.frame.maxY-content.maxY)
        guard content.size==CGSize(width:640,height:360),web.convert(web.bounds,to:surface)==Self.webBounds,
              [CGFloat(1),CGFloat(2)].contains(window.backingScaleFactor)
        else { onFailure("fixtureGeometry"); throw ScalarFault.identity }
        return NativeObservation(id:id,frame:frame,offset:offset,
                                 scale:window.backingScaleFactor,focusChanges:focusChanges)
    }
    func validateNative(_ target:ExactTarget) -> Bool {
        (try? native())==target.native
    }
    func observed(onFailure: (String) -> Void = { _ in }) async throws -> ExactTarget {
        let before=try native(onFailure: onFailure)
        let script = """
        ({vis:document.visibilityState,focus:document.hasFocus(),w:innerWidth,h:innerHeight,
          marker:document.getElementById('marker')?.textContent,ready:document.readyState,
          focusEpoch:window.fixtureFocusEpoch, rect:(()=>{let r=document.getElementById('marker').getBoundingClientRect();
              return [r.x,r.y,r.width,r.height]})()})
        """
        let value: Any?
        do { value=try await web.evaluateJavaScript(script) }
        catch { onFailure("fixtureDOMCallbackError"); throw error }
        guard before == (try native(onFailure: onFailure))
        else { onFailure("fixtureNativeChangedAcrossDOM"); throw ScalarFault.stateChanged }
        guard let d=value as? [String:Any],d["vis"] as? String=="visible",
              d["focus"] as? Bool==true,d["w"] as? Int==600,d["h"] as? Int==180,
              d["marker"] as? String=="CRW WK TEXT",d["ready"] as? String=="complete",
              let epoch=d["focusEpoch"] as? Int,let r=d["rect"] as? [Double],r.count==4,
              r.allSatisfy(\.isFinite),r[0]==24,r[1]==110,r[2]>0,r[3]>0
        else { onFailure("fixtureDOMMismatch"); throw ScalarFault.stateChanged }
        return ExactTarget(native:before,domFocusChanges:epoch,markerRect:r)
    }
    func require(_ reference:ExactTarget) async throws {
        guard try await observed()==reference else {throw ScalarFault.stateChanged}
    }
    func proveWKPaint() async throws -> Bool {
        let config=WKSnapshotConfiguration()
        config.rect=web.bounds;config.afterScreenUpdates=true;config.snapshotWidth=600
        let image=try await web.takeSnapshot(configuration:config)
        guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return false}
        return try wkPaintPositive(cg)
    }
}
