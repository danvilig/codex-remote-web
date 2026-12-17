import AppKit
import QuartzCore
import Foundation

let outerStages:[Phase] = [.a0,.a1,.b,.a2]
let outerMarker=Marker("Outer AppKit host control",Rect(37,137,38,9),[170,40,220])

final class MarkedHost:NSView {
    private(set) weak var sentinel:CALayer?
    override var isFlipped:Bool { true }
    override func makeBackingLayer() -> CALayer {
        let l=super.makeBackingLayer()
        sentinel=l
        return l
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor(srgbRed:170.0/255,green:40.0/255,blue:220.0/255,alpha:1).setFill()
        CGRect(x:20,y:3,width:50,height:13).fill()
    }
}

struct OuterRead:Codable,Equatable {
    let model:[Int]?, presentation:[Int]?
    let explicit:Bool, sentinel:Int?
    func base() -> Bool {
        // An unobserved or stale presentation is not the settled A topology.
        guard let model,let presentation,model.count>=2,presentation==model,!explicit
        else { return false }
        return sentinel.map { !model.contains($0) } ?? true
    }
    func changed(from a:OuterRead) -> Bool {
        guard let model,let base=a.model,let sentinel,explicit,
              model.first==base.first, model.last==base.last, model != base,
              model.contains(sentinel),!base.contains(sentinel),presentation==model
        else { return false }
        return true
    }
}

final class LayerIdentities {
    private final class Entry {
        weak var layer:CALayer?
        init(_ l:CALayer){ layer=l }
    }
    private var entries:[Entry]=[]
    private func token(_ l:CALayer) -> Int? {
        if let i=entries.firstIndex(where:{$0.layer===l}) { return i }
        guard entries.count<96 else { return nil }
        entries.append(Entry(l));return entries.count-1
    }
    private func chain(_ start:CALayer?, root:CALayer, presented:Bool) -> [Int]? {
        var node=start
        var chain:[Int]=[]
        while let p=node {
            let model=presented ? p.model() : p
            guard let id=token(model),chain.count<16,!chain.contains(id) else { return nil }
            chain.append(id)
            if model===root { return chain }
            node=p.superlayer
        }
        return nil
    }
    @MainActor func observe(web:NSView,host:MarkedHost,root:NSView) -> OuterRead {
        guard let r=root.layer,let window=root.window,window.contentView===root,web.window===window,
              host.superview===root,web.superview===host
        else { return OuterRead(model:nil,presentation:nil,explicit:host.wantsLayer,sentinel:nil) }
        let effective=host.sentinel.flatMap { host.layer === $0 ? token($0) : nil }
        return OuterRead(model:chain(web.layer,root:r,presented:false),
                         presentation:chain(web.layer?.presentation(),root:r,presented:true),
                         explicit:host.wantsLayer,sentinel:effective)
    }
}

func qualifiedOuterRead(_ a:Target?,_ b:Target?,_ reference:Target?,expectedOwner:Int32) -> OuterRead? {
    guard let a,let b,let ref=reference,let outer=a.outer,outer==b.outer,
          let focus=ref.appFocusEpoch,let dom=ref.domFocusEpoch,a.pid==expectedOwner,b.pid==expectedOwner,
          a.appFocusEpoch==focus,b.appFocusEpoch==focus,a.domFocusEpoch==dom,b.domFocusEpoch==dom,
          a.windowOcclusionMask==ref.windowOcclusionMask, b.windowOcclusionMask==ref.windowOcclusionMask,
          observedState(a,b,reference:ref) == .activeFocused
    else { return nil }
    return outer
}
func readyOuterBaseline(_ states:[OuterRead?],_ images:[Pixels]) -> Bool {
    guard states.count>=2,images.count>=2,let a=states[0],let b=states[1],a.base(),b.base(),
          a.model==b.model,images[0] == .foregroundMissing,images[1] == .foregroundMissing else { return false }
    return true
}
enum OuterOutcome:String {
    case inconclusive, stableLossDespiteHostChange, restoredThenLost
}
func outerOutcome(_ states:[OuterRead?],_ images:[Pixels],_ internalPositive:Bool) -> OuterOutcome {
    guard states.count==4,images.count==4,internalPositive,
          readyOuterBaseline(states,images),let a=states.first ?? nil,let b=states[2],let a2=states[3],
          a2.base(),a2.model==a.model,b.changed(from:a),images[3] == .foregroundMissing else { return .inconclusive }
    if images[2] == .foregroundMissing { return .stableLossDespiteHostChange }
    if images[2] == .foregroundPresent { return .restoredThenLost }
    return .inconclusive
}
func outerTests() throws {
    let a=OuterRead(model:[1,2,3],presentation:[1,2,3],explicit:false,sentinel:nil)
    let b=OuterRead(model:[1,4,3],presentation:[1,4,3],explicit:true,sentinel:4)
    let inherited=OuterRead(model:[1,2,3],presentation:[1,2,3],explicit:true,sentinel:nil)
    let noPresentation=OuterRead(model:[1,4,3],presentation:nil,explicit:true,sentinel:4)
    let substituted=OuterRead(model:[5,4,3],presentation:[5,4,3],explicit:true,sentinel:4)
    let changedSham=OuterRead(model:[1,7,3],presentation:[1,7,3],explicit:false,sentinel:nil)
    let omittedAPresentation=OuterRead(model:[1,2,3],presentation:nil,explicit:false,sentinel:nil)
    let staleBPresentationAtA=OuterRead(model:[1,2,3],presentation:[1,4,3],explicit:false,sentinel:nil)
    let staleAPresentationAtB=OuterRead(model:[1,4,3],presentation:[1,2,3],explicit:true,sentinel:4)
    let x=Pixels.foregroundMissing, o=Pixels.foregroundPresent, u=Pixels.inconclusive
    var n=0
    func check(_ v:Bool,_ name:String)throws {
        guard v else { throw Fault("FAIL outer-host: "+name) }
        n += 1; print("PASS outer-host: \(name)")
    }
    try check(outerOutcome([a,a,b,a],[x,x,o,x],true) == .restoredThenLost,"real matched topology plus reverse signal")
    try check(outerOutcome([a,a,b,a],[x,x,x,x],true) == .stableLossDespiteHostChange,"qualified no effect")
    try check(outerOutcome([a,a,inherited,a],[x,x,o,x],true) == .inconclusive,"nominal property only")
    try check(outerOutcome([a,a,noPresentation,a],[x,x,o,x],true) == .inconclusive,"presentation missing")
    try check(outerOutcome([a,a,substituted,a],[x,x,o,x],true) == .inconclusive,"WK anchor did not remain")
    try check(outerOutcome([a,a,b,b],[x,x,o,x],true) == .inconclusive,"rolled-back topology not observed")
    try check(outerOutcome([a,a,b,a],[x,x,o,o],true) == .inconclusive,"not a reversible pixel effect")
    try check(outerOutcome([a,changedSham,b,a],[x,x,o,x],true) == .inconclusive,"layout sham changed observed topology")
    try check(!readyOuterBaseline([omittedAPresentation,a],[x,x]),"missing A0 presentation forbids B")
    try check(!readyOuterBaseline([a,omittedAPresentation],[x,x]),"missing A1 presentation forbids B")
    try check(!readyOuterBaseline([a,staleBPresentationAtA],[x,x]),"presentation-only sham change forbids B")
    try check(outerOutcome([a,a,b,omittedAPresentation],[x,x,o,x],true) == .inconclusive,"missing A2 presentation")
    try check(outerOutcome([a,a,b,staleBPresentationAtA],[x,x,x,x],true) == .inconclusive,"stale B at A2 cannot prove stable loss")
    try check(outerOutcome([a,a,b,staleBPresentationAtA],[x,x,o,x],true) == .inconclusive,"stale B at A2 cannot prove reversible restoration")
    try check(outerOutcome([a,a,staleAPresentationAtB,a],[x,x,o,x],true) == .inconclusive,"stale A presentation at B")
    try check(outerOutcome([a,a,b,a],[x,x,o,x],false) == .inconclusive,"internal reference absent")
    try check(outerOutcome([a,a,b,a],[x,x,u,x],true) == .inconclusive,"dual capture controls not qualified")
    let controls=(0..<5).map{Score(name:"c\($0)",matched:20,total:20,threshold:0.9)}
    let absent=(0..<3).map{Score(name:"x\($0)",matched:0,total:20,threshold:0.9)}
    let good=controls+absent
    var bad=good;bad[3] = .init(name:"host",matched:0,total:20,threshold:0.9)
    try check(externalPixels([good,good])==x && externalPixels([good,bad])==u,"in-wrapper native neutral control required in both APIs")
    print("PASS \(n) qualified decisions; no real AppKit presentation, capture or GUI")
}
