import CoreGraphics
import Foundation

private struct OfflineFailure:Error { let name:String }
enum NewOfflineControls {
    static func run() throws {
        var passed=0
        func check(_ name:String,_ condition:@autoclosure () throws -> Bool) throws {
            guard try condition() else {throw OfflineFailure(name:name)}
            passed+=1;print("PASS \(name)")
        }
        let selected=["--hosted-own-window-once"]
        let sha=String(repeating:"1a",count:20)
        let env=["GITHUB_ACTIONS":"true","CI":"true","RUNNER_OS":"macOS","RUNNER_ARCH":"ARM64",
          "RUNNER_ENVIRONMENT":"github-hosted","GITHUB_REPOSITORY":"danvilig/codex-remote-web",
          "GITHUB_REF":OwnedEntryGate.ref,"GITHUB_WORKFLOW_REF":OwnedEntryGate.path,
          "GITHUB_EVENT_NAME":"push","GITHUB_RUN_ATTEMPT":"1","GITHUB_JOB":"owned_window_once",
          "GITHUB_RUN_ID":"602002","GITHUB_SHA":sha,"GITHUB_WORKFLOW_SHA":sha]
        func facts(_ environment:[String:String],uid:UInt32=501,pid:Int32=301,
                   bundle:String?=OwnedEntryGate.bundle,os:String=OwnedEntryGate.osBuild,
                   wk:String=OwnedEntryGate.wkBuild)->RunFacts {
            .init(environment:environment,uid:uid,pid:pid,bundleID:bundle,systemBuild:os,kitBuild:wk)
        }
        func without(_ k:String) -> [String:String] { var c=env;c.removeValue(forKey:k);return c }
        func override(_ k:String,_ value:String) -> [String:String] { var c=env;c[k]=value;return c }
        try check("offline selector independent of hosted facts",
                  OwnedEntryGate.mode(arguments:["--offline-self-test"],facts:facts([:],uid:0,bundle:nil)) == .offline)
        try check("same exact standalone hosted configuration qualifies only pure gate",
                  OwnedEntryGate.mode(arguments:selected,facts:facts(env)) == .hosted)
        try check("no args or unexpected args cannot create GUI",
             OwnedEntryGate.mode(arguments:[],facts:facts(env)) == .refused &&
             OwnedEntryGate.mode(arguments:selected+["--scope","all"],facts:facts(env)) == .refused)
        try check("all fourteen hosted environment claims are mandatory",
                  env.keys.allSatisfy{ OwnedEntryGate.mode(arguments:selected,facts:facts(without($0))) == .refused })
        try check("reject physical host release, wrong WebKit, wrong identity and root",
                  OwnedEntryGate.mode(arguments:selected,facts:facts(env,os:"26C62")) == .refused &&
                  OwnedEntryGate.mode(arguments:selected,facts:facts(env,wk:"other")) == .refused &&
                  OwnedEntryGate.mode(arguments:selected,facts:facts(env,bundle:nil)) == .refused &&
                  OwnedEntryGate.mode(arguments:selected,facts:facts(env,uid:0)) == .refused &&
                  OwnedEntryGate.mode(arguments:selected,facts:facts(env,pid:1)) == .refused)
        try check("reject retries, self-hosted, mismatched workflow SHA, nonnumeric run id and production ref",
                  [("GITHUB_RUN_ATTEMPT","2"),("RUNNER_ENVIRONMENT","self-hosted"),("GITHUB_WORKFLOW_SHA",String(repeating:"1",count:40)),
                   ("GITHUB_RUN_ID","run2"),("GITHUB_REF","refs/heads/develop")].allSatisfy {
                      OwnedEntryGate.mode(arguments:selected,facts:facts(override($0.0,$0.1))) == .refused })
        try check("console preflight requires same nonroot login and announced console",
            ConsoleFacts(effective:501,console:501,session:501,onConsole:true,loginDone:true).admitted &&
            !ConsoleFacts(effective:501,console:502,session:501,onConsole:true,loginDone:true).admitted &&
            !ConsoleFacts(effective:501,console:501,session:502,onConsole:true,loginDone:true).admitted &&
            !ConsoleFacts(effective:501,console:501,session:501,onConsole:false,loginDone:true).admitted &&
            !ConsoleFacts(effective:501,console:501,session:501,onConsole:true,loginDone:false).admitted &&
            !ConsoleFacts(effective:0,console:0,session:0,onConsole:true,loginDone:true).admitted)
        let valid:[String:Any]=[kCGSessionUserIDKey:NSNumber(value:UInt32(501)),
                                kCGSessionOnConsoleKey:NSNumber(value:true),
                                kCGSessionLoginDoneKey:NSNumber(value:true)]
        func authenticated(_ dict:[String:Any]?,uid:UInt32=501,owner:UInt32=501)->Bool {
            TrustedConsoleGate.facts(effective:uid,console:owner,dict)?.admitted==true
        }
        func changed(_ key:String,_ value:Any?) -> [String:Any] {
            var fixture=valid;fixture[key]=value;return fixture
        }
        try check("public Swift console keys accept nominal typed dictionary without consulting a live session",
                  authenticated(valid))
        let previouslyLiteral="kCGSSessionLoginDoneKey"
        let noLogin=changed(kCGSessionLoginDoneKey,nil)
        let oldOnly=noLogin.merging([previouslyLiteral:NSNumber(value:true)]){_,new in new}
        try check("formerly hardcoded login alias alone never qualifies; modern public key positively attested",
                  previouslyLiteral != kCGSessionLoginDoneKey && !authenticated(oldOnly) && authenticated(valid))
        try check("CFNumber UID exact range; do not accept Number/Boolean aliases or truncation",
                  !authenticated(changed(kCGSessionUserIDKey,NSNumber(value:501.5))) &&
                  !authenticated(changed(kCGSessionUserIDKey,NSNumber(value:Int64(4_294_967_797)))) &&
                  !authenticated(changed(kCGSessionUserIDKey,NSNumber(value:Int64(-4_294_966_795)))) &&
                  !authenticated(changed(kCGSessionUserIDKey,NSNumber(value:true)),uid:1,owner:1))
        try check("CFBoolean flags are not truthy integers and missing fields fail closed",
                  !authenticated(changed(kCGSessionOnConsoleKey,NSNumber(value:1))) &&
                  !authenticated(changed(kCGSessionLoginDoneKey,NSNumber(value:1))) &&
                  !authenticated(changed(kCGSessionLoginDoneKey,NSNumber(value:false))) &&
                  !authenticated(changed(kCGSessionOnConsoleKey,nil)) && !authenticated(nil))
        try check("public session parser preserves independent nonroot owner and Quartz UID correspondence",
                  !authenticated(valid,uid:0,owner:0) && !authenticated(valid,owner:502) &&
                  !authenticated(changed(kCGSessionUserIDKey,NSNumber(value:UInt32(502)))))
        func frame(_ tick:UInt64,_ cb:UInt64,epoch:Int=0,nonce:Int=0) -> ObservedFrame {
            .init(witness:Witness(tick:tick,finalNativePhase:epoch,nativeNonce:nonce,nativeAndMetalControls:true,
                                  webBackdrop:true,foreground:.shown),callbackAt:cb)
        }
        var g=FrameGate()
        g.frameStarted();g.arm(.init(epoch:0,nonce:0,issuedAt:10));g.frame(frame(8,9))
        try check("no prechallenge stream sample admits",try g.take()==nil)
        g.frame(frame(12,13,nonce:1))
        try check("no wrong nonce stream sample admits",try g.take()==nil)
        g.frame(frame(14,15))
        try check("fresh matched nonce emitted exactly once",try g.take()?.witness.tick==14 && g.take()==nil)
        g.arm(.init(epoch:0,nonce:1,issuedAt:16));g.frame(frame(17,18,nonce:1))
        try check("fresh postchallenge frame admits only next nonce",try g.take()?.witness.nativeNonce==1)
        g.beginStop();g.frameStopped();g.fenceStop(at:21)
        try g.requireCleanStop()
        try check("stop cleanly drains ownership state",g.stopped && g.matched==2)
        g.frame(frame(22,23))
        try check("misbehaving late complete callback fails verified cleanup",g.fault == .lifecycle)
        var unsafe=FrameGate();unsafe.frame(frame(40,35))
        try check("reject window server tick after callback",unsafe.fault == .invalidTimestamp)
        var reverse=FrameGate();reverse.frame(frame(40,41));reverse.frame(frame(40,42))
        try check("reject duplicate or nonincreasing actual display time",reverse.fault == .invalidTimestamp)
        var receiptTime=FrameGate();receiptTime.frame(frame(40,65));receiptTime.frame(frame(41,61))
        try check("reject reverse callback order despite increasing display time",receiptTime.fault == .invalidTimestamp)
        var stopped=FrameGate();stopped.beginStop();stopped.frame(frame(40,45));stopped.fenceStop(at:42)
        try check("late pre-fence callback cannot hide after stop acknowledgement",stopped.fault == .lifecycle)
        var wrong=FrameGate();let allowed=wrong.receive(foreign:true)
        try check("foreign or non-screen callback never reaches pixel decoder",!allowed && wrong.fault == .identity)
        var count=FrameGate()
        for _ in 0..<144 { _=count.receive() }
        let extra=count.receive()
        try check("strict callback count bound",!extra && count.fault == .overBudget && count.callbacks == 145)
        var lifecycle=FrameGate()
        lifecycle.arm(.init(epoch:0,nonce:0,issuedAt:20));lifecycle.arm(.init(epoch:0,nonce:1,issuedAt:21))
        try check("overlapping challenge marks lifecycle invalid",lifecycle.fault == .lifecycle)
        var unexpected=FrameGate();unexpected.frameStopped()
        try check("unexpected stop status is not normal cleanup",unexpected.fault == .lifecycle)
        var startup=FrameGate();startup.frameStarted();startup.frameStarted()
        try check("second stream start notification is inadmissible",startup.fault == .lifecycle)

        try check("internal software paint validates expected 600x180 crop",
                  try wkPaintPositive(paint(600,180,present:true)))
        try check("internal software paint validates exact 2x complete crop",
                  try wkPaintPositive(paint(1200,360,present:true)))
        try check("internal backdrop alone is not positive software foreground",
                  try !wkPaintPositive(paint(600,180,present:false)))
        let wrongSize=try paint(599,180,present:true)
        var rejected=false
        do {_=try wkPaintPositive(wrongSize)}
        catch ScoreError.geometry {rejected=true}
        try check("internal wrong crop rejects before use",rejected)
        print("\(passed)/\(passed) new harness controls (synthetic, no AppKit initialization, SCK capture, or CI)")
    }
    static func paint(_ w:Int,_ h:Int,present:Bool) throws -> CGImage {
        let scale=w==1200 ? 2:1
        var a=Array(repeating:UInt8(0),count:w*h*4)
        func rect(_ x:Int,_ y:Int,_ ww:Int,_ hh:Int,_ r:UInt8,_ g:UInt8,_ b:UInt8) {
            let x1=min(w,(x+ww)*scale),y1=min(h,(y+hh)*scale)
            if x*scale>=x1 || y*scale>=y1 {return}
            for y0 in y*scale..<y1 {for x0 in x*scale..<x1 {
                let i=(y0*w+x0)*4;a[i]=r;a[i+1]=g;a[i+2]=b;a[i+3]=255
            }}
        }
        rect(0,0,600,180,20,45,100)
        if present {rect(26,25,106,56,255,0,255);rect(166,24,108,60,0,255,0);rect(31,115,122,5,255,255,255)}
        guard let p=CGDataProvider(data:Data(a) as CFData),let c=CGColorSpace(name:CGColorSpace.sRGB),
              let image=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:c,
                    bitmapInfo:CGBitmapInfo(rawValue:CGBitmapInfo.byteOrder32Big.rawValue |
                                               CGImageAlphaInfo.premultipliedLast.rawValue),provider:p,decode:nil,
                    shouldInterpolate:false,intent:.defaultIntent) else { throw OfflineFailure(name:"generate WK test buffer") }
        return image
    }
}
