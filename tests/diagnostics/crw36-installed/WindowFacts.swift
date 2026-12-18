import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO

enum Refused: Error { case input }
func need(_ cond: Bool) throws { if !cond { throw Refused.input } }
func output(_ obj: [String: Any]) throws {
    let b=try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    FileHandle.standardOutput.write(b); print()
}
private enum OwnerRefusal: String, Error {
    case host = "owner_probe_host"
    case input = "owner_probe_input"
    case pathUnreadable = "owner_executable_unavailable"
    case pathMismatch = "owner_executable_mismatch"
    case permission = "owner_capture_preflight"
    case noQuartz = "owner_quartz_unavailable"
    case badQuartz = "owner_quartz_shape"
    case noWindow = "owner_window_absent"
    case multiple = "owner_window_not_single"
    case windowID = "owner_window_identity"
    case ownerPID = "owner_pid_identity"
    case noOnscreen = "owner_onscreen_unknown"
    case offscreen = "owner_offscreen"
    case noBounds = "owner_bounds_unavailable"
}
private func singletonWindowIDs(_ id: CGWindowID) throws -> CFArray {
    // The CG window-list ABI stores integer ID bits in pointer-sized slots,
    // not CFNumber objects (see Apple's Son of Grab CFArray construction).
    // No CFType callbacks: these slots are never dereferenced or retained.
    guard id>1 else { throw OwnerRefusal.input }
    var slot=UnsafeRawPointer(bitPattern:UInt(id))
    guard let one=CFArrayCreate(kCFAllocatorDefault,&slot,1,nil) else { throw OwnerRefusal.input }
    return one
}
private func ownerBounds(_ raw: CFArray?, window: UInt32, pid: Int32) throws -> CGRect {
    guard let raw else { throw OwnerRefusal.noQuartz }
    guard let rows = raw as? [[String:Any]] else { throw OwnerRefusal.badQuartz }
    guard !rows.isEmpty else { throw OwnerRefusal.noWindow }
    guard rows.count == 1, let row=rows.first else { throw OwnerRefusal.multiple }
    guard (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == window else { throw OwnerRefusal.windowID }
    guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid else { throw OwnerRefusal.ownerPID }
    guard let onscreen=row[kCGWindowIsOnscreen as String] as? NSNumber else { throw OwnerRefusal.noOnscreen }
    guard onscreen.boolValue == true else { throw OwnerRefusal.offscreen }
    guard let dict=row[kCGWindowBounds as String] as? [String:Any],
          let bounds=CGRect(dictionaryRepresentation:dict as CFDictionary) else { throw OwnerRefusal.noBounds }
    return bounds
}
private func owned(_ a: [String]) throws {
    let e=ProcessInfo.processInfo.environment
    guard a.count == 3 && e["CRW36_LOCAL_DRIVER_ENABLE"] == "installed-window-controlled"
             && e["RUNNER_ENVIRONMENT"] == "github-hosted" && e["GITHUB_ACTIONS"] == "true"
             && e["GITHUB_REPOSITORY"] == "danvilig/codex-remote-web" && e["GITHUB_ACTOR"] == "danvilig"
             && e["GITHUB_REF"] == "refs/heads/codex/crw36-owner-single-window-abi"
             && e["GITHUB_JOB"] == "installed_owner_b_only_once" && e["GITHUB_RUN_ATTEMPT"] == "1"
             && ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { throw OwnerRefusal.host }
    var os=[CChar](repeating:0,count:64); var sz=os.count
    guard sysctlbyname("kern.osversion",&os,&sz,nil,0) == 0 && String(cString:os) == "26A434" else { throw OwnerRefusal.host }
    guard let pid=Int32(a[0]), pid>1, let wid=UInt32(a[1]), wid>1 else { throw OwnerRefusal.input }
    var buf=[CChar](repeating:0,count:4096)
    let n=proc_pidpath(pid,&buf,UInt32(buf.count))
    guard n>0 && n<buf.count else { throw OwnerRefusal.pathUnreadable }
    let path:(String)->String = { URL(fileURLWithPath:$0).resolvingSymlinksInPath().path }
    guard path(String(cString:buf)) == path(a[2]) else { throw OwnerRefusal.pathMismatch }
    guard CGPreflightScreenCaptureAccess() else { throw OwnerRefusal.permission }
    // Still only the single known window; no metadata or graphics enumeration.
    let one=try singletonWindowIDs(wid)
    let rect=try ownerBounds(CGWindowListCreateDescriptionFromArray(one),window:wid,pid:pid)
    try output(["pid":pid,"window":wid,"bounds":[rect.minX,rect.minY,rect.width,rect.height]])
}
private func family(_ a: [String]) throws {
    let e = ProcessInfo.processInfo.environment
    try need(a.count == 3 && e["CRW36_LOCAL_DRIVER_ENABLE"] == "installed-window-controlled"
             && e["RUNNER_ENVIRONMENT"] == "github-hosted" && e["GITHUB_ACTIONS"] == "true"
             && e["GITHUB_REPOSITORY"] == "danvilig/codex-remote-web" && e["GITHUB_ACTOR"] == "danvilig"
             && e["GITHUB_REF"] == "refs/heads/codex/crw36-owner-single-window-abi"
             && e["GITHUB_JOB"] == "installed_owner_b_only_once" && e["GITHUB_RUN_ATTEMPT"] == "1")
    var os = [CChar](repeating:0,count:64); var sz = os.count
    try need(sysctlbyname("kern.osversion",&os,&sz,nil,0) == 0 && String(cString:os) == "26A434")
    guard let gui = Int32(a[0]),gui>1,let agent = Int32(a[1]),agent>1,gui != agent else {throw Refused.input}
    let normalized:(String)->String = {URL(fileURLWithPath:$0).resolvingSymlinksInPath().path}
    let app = normalized(a[2])
    try need(app == a[2] && app.hasSuffix("/Codex Remote Web.app/Contents/MacOS/Codex Remote Web"))
    let contents = URL(fileURLWithPath:app).deletingLastPathComponent().deletingLastPathComponent().path
    func inspect(_ pid:Int32,_ expected:String) throws -> proc_bsdinfo {
        var info=proc_bsdinfo(), path=[CChar](repeating:0,count:4096)
        let bytes=proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,Int32(MemoryLayout<proc_bsdinfo>.size))
        let n=proc_pidpath(pid,&path,UInt32(path.count))
        try need(bytes==Int32(MemoryLayout<proc_bsdinfo>.size) && n>0 && n<path.count &&
            info.pbi_pid==UInt32(pid) && info.pbi_uid==getuid() && info.pbi_start_tvsec>0 &&
            normalized(String(cString:path))==expected)
        return info
    }
    let appInfo = try inspect(gui,app)
    let agentPath = contents+"/Resources/gateway/codex-remote-web"
    let agentInfo = try inspect(agent,agentPath)
    guard let background = Int32(exactly:agentInfo.pbi_ppid),background>1,background != gui,background != agent
    else {throw Refused.input}
    let bgPath = contents+"/Helpers/Background.app/Contents/MacOS/Background"
    let bg = try inspect(background,bgPath)
    try need(bg.pbi_ppid==UInt32(gui))
    func token(_ x:proc_bsdinfo)->String {"\(x.pbi_start_tvsec):\(x.pbi_start_tvusec)"}
    // Re-read the identities after the ancestry check. This is a bracket,
    // not global visibility or complete launch surveillance.
    let appAgain=try inspect(gui,app), agentAgain=try inspect(agent,agentPath), bgAgain=try inspect(background,bgPath)
    try need(token(appInfo)==token(appAgain) && token(agentInfo)==token(agentAgain) &&
             token(bg)==token(bgAgain) && agentAgain.pbi_ppid==UInt32(background) && bgAgain.pbi_ppid==UInt32(gui))
    try output(["app":gui,"agent":agent,"background":background,
                "appBirth":token(appInfo),"agentBirth":token(agentInfo),"backgroundBirth":token(bg)])
}
struct Pix {
    let width:Int, height:Int, rgba:[UInt8]
    func sample(_ r:CGRect, _ predicate:(Int,Int,Int,Int)->Bool) throws -> Int {
        try need(r.minX.isFinite && r.minY.isFinite && r.maxX.isFinite && r.maxY.isFinite &&
                 r.minX >= 0 && r.minY >= 0 && r.maxX <= CGFloat(width) && r.maxY <= CGFloat(height) &&
                 r.width >= 2 && r.height >= 2)
        var n=0
        for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) {
            let i=(y*width+x)*4
            if predicate(Int(rgba[i]),Int(rgba[i+1]),Int(rgba[i+2]),Int(rgba[i+3])) { n+=1 }
        } }
        return n
    }
}
private func load(_ path:String) throws -> Pix {
    let u=URL(fileURLWithPath:path)
    guard let source=CGImageSourceCreateWithURL(u as CFURL,nil),
          let im=CGImageSourceCreateImageAtIndex(source,0,nil),(100...3150).contains(im.width),(100...2200).contains(im.height),
          let cs=CGColorSpace(name:CGColorSpace.sRGB),
          let c=CGContext(data:nil,width:im.width,height:im.height,bitsPerComponent:8,bytesPerRow:im.width*4,space:cs,
                          bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue|CGImageAlphaInfo.premultipliedLast.rawValue),
          let p=c.data?.assumingMemoryBound(to:UInt8.self)
    else { throw Refused.input }
    c.setBlendMode(.copy)
    c.draw(im,in:CGRect(x:0,y:0,width:im.width,height:im.height))
    return Pix(width:im.width,height:im.height,rgba:Array(UnsafeBufferPointer(start:p,count:im.width*im.height*4)))
}
func rect(_ a:[Double]) throws -> CGRect {
    try need(a.count == 4 && a.allSatisfy {$0.isFinite && abs($0)<4200} && a[2]>0 && a[3]>0)
    return CGRect(x:a[0],y:a[1],width:a[2],height:a[3])
}
func scaled(_ r:CGRect, _ factor:Double) -> CGRect {
    let l=ceil(r.minX*factor), t=ceil(r.minY*factor), w=floor(r.maxX*factor)-l, h=floor(r.maxY*factor)-t
    return CGRect(x:l,y:t,width:w,height:h)
}
func read(_ pix:Pix, size:[Double], web:CGRect, marker:CGRect?) throws -> [String:Any] {
    try need(size.count==2 && size.allSatisfy{$0>=300 && $0<=3150})
    let scale=Double(pix.width)/size[0]
    try need([1.0,2.0].contains(scale) && Double(pix.height)==size[1]*scale &&
             web.width>=200 && web.height>=300)
    let webROI=CGRect(x:web.minX+20,y:web.minY+90,width:180,height:210)
    try need(CGRect(x:0,y:0,width:size[0],height:size[1]).contains(webROI))
    let w=scaled(webROI,scale), total=Int(w.width*w.height)
    let webAlpha=try pix.sample(w) {_,_,_,a in a==255}
    let mute=try pix.sample(w) {r,g,b,_ in max(r,g,b)<166}
    let pale=try pix.sample(w) {r,g,b,_ in min(r,g,b)>204}
    try need(webAlpha==total && total==Int(37800*scale*scale) && pale*2>total)
    var value:[String:Any]=["webDark":mute,"webLight":pale,"webArea":total,"scale":scale,
                            "sha":SHA256.hash(data:Data(pix.rgba)).map{String(format:"%02x",$0)}.joined()]
    if let m=marker {
        // Disjoint from WebKit is necessary but not sufficient: a region
        // beside/below WebKit is not the product titlebar.
        try need(!m.intersects(web) && m.minY >= 0 && m.maxY <= web.minY &&
                 CGRect(x:0,y:0,width:size[0],height:size[1]).contains(m) && m.width>=24 && m.height>=12)
        let left=scaled(CGRect(x:m.minX+3,y:m.minY+3,width:8,height:6),scale)
        let right=scaled(CGRect(x:m.midX+3,y:m.minY+3,width:8,height:6),scale)
        let area=Int(left.width*left.height)
        try need(area==Int(48*scale*scale) && Int(right.width*right.height)==area &&
                 (try pix.sample(left){ _,_,_,a in a==255 })==area &&
                 (try pix.sample(right){ _,_,_,a in a==255 })==area)
        value["markerArea"]=area
        value["a"]=try pix.sample(left){r,g,b,_ in r>=229 && g<=26 && b>=229}
        value["b"]=try pix.sample(right){r,g,b,_ in r<=26 && g>=229 && b>=229}
    }
    return value
}
private func ownerSyntheticTests() throws {
    let uid: UInt32=8, pid: Int32=9
    let number=kCGWindowNumber as String, owner=kCGWindowOwnerPID as String
    let on=kCGWindowIsOnscreen as String, bounds=kCGWindowBounds as String
    // CoreFoundation persistence test only. The old NSNumber CFArray has a
    // single entry too, but its raw element is not the integer CGWindowID.
    for id in [CGWindowID(2),21,0x80000123,CGWindowID.max] {
        let exact=try singletonWindowIDs(id)
        let boxed=[NSNumber(value:id)] as CFArray
        try need(CFArrayGetCount(exact)==1 && CFArrayGetCount(boxed)==1 &&
                 UInt(bitPattern:CFArrayGetValueAtIndex(exact,0))==UInt(id) &&
                 UInt(bitPattern:CFArrayGetValueAtIndex(boxed,0)) != UInt(id))
    }
    for bad in [CGWindowID(0),1] {
        do { _=try singletonWindowIDs(bad); throw Refused.input }
        catch OwnerRefusal.input {}
    }
    // Real CoreGraphics bridge, with both primary and secondary-display
    // global positions and fractional point dimensions. No window API.
    let testRects=[CGRect(x:13.5,y:15.25,width:960,height:620),
                   CGRect(x:-1200.25,y:-420.5,width:960.5,height:620.25)]
    var row: [String:Any] = [number:NSNumber(value:uid), owner:NSNumber(value:pid), on:kCFBooleanTrue as Any]
    for r in testRects {
        row[bounds]=r.dictionaryRepresentation
        let resolved=try ownerBounds([row] as CFArray,window:uid,pid:pid)
        try need(resolved==r)
    }
    func requireReason(_ raw: CFArray?, _ expected: OwnerRefusal) throws {
        do { _=try ownerBounds(raw,window:uid,pid:pid) }
        catch let reason as OwnerRefusal { try need(reason==expected); return }
        throw Refused.input
    }
    try requireReason(nil,.noQuartz)
    try requireReason([1] as CFArray,.badQuartz)
    try requireReason([] as CFArray,.noWindow)
    try requireReason([row,row] as CFArray,.multiple)
    for (key, value, reason) in [(number, NSNumber(value:100), OwnerRefusal.windowID),
                                 (owner, NSNumber(value:101), OwnerRefusal.ownerPID),
                                 (on, NSNumber(value:false), OwnerRefusal.offscreen)] {
        try requireReason([row.merging([key:value]) {_,new in new}] as CFArray,reason)
    }
    for (key,reason) in [(on,OwnerRefusal.noOnscreen),(bounds,OwnerRefusal.noBounds)] {
        var missing=row; missing.removeValue(forKey:key)
        try requireReason([missing] as CFArray,reason)
    }
}
@main struct Main {
    static func main() {
        do {
            let a=Array(CommandLine.arguments.dropFirst())
            guard let op=a.first else { throw Refused.input }
            switch op {
            case "owner": try owned(Array(a.dropFirst()))
            case "family": try family(Array(a.dropFirst()))
            case "pixels":
                try need(a.count==5 || a.count==6)
                let rawNum:(String)throws->[Double] = {v in
                    try v.split(separator:",",omittingEmptySubsequences:false).map { token in
                        guard let n=Double(token), n.isFinite else { throw Refused.input }
                        return n
                    }
                }
                let p=try load(a[1]), size=try rawNum(a[2]), w=try rect(rawNum(a[3]))
                try need(a[4]=="readPixelsOnly")
                let m=a.count==6 ? try rect(rawNum(a[5])) : nil
                try output(read(p,size:size,web:w,marker:m))
            case "owner-selftest":
                try need(a.count==1)
                try ownerSyntheticTests()
                print("Synthetic Quartz owner/bounds and fixed-refusal tests pass; no window queried or captured.")
            case "selftest":
                try need(a.count==1)
                var data=[UInt8](repeating:255,count:400*400*4)
                for y in 6..<12 { for x in 343..<351 { data[(y*400+x)*4+1]=0 } }
                for y in 6..<12 { for x in 357..<365 { data[(y*400+x)*4]=0 } }
                let web=CGRect(x:0,y:40,width:330,height:360)
                let pix=Pix(width:400,height:400,rgba:data)
                let qualified=try read(pix,size:[400,400],web:web,marker:CGRect(x:340,y:3,width:28,height:14))
                try need((qualified["a"] as? Int)==48 && (qualified["b"] as? Int)==48 &&
                         (qualified["webDark"] as? Int)==0 && (qualified["webArea"] as? Int)==37800)
                for invalid in [CGRect(x:10,y:95,width:28,height:14),CGRect(x:393,y:3,width:28,height:14),
                    CGRect(x:350,y:150,width:28,height:14),CGRect(x:340,y:34,width:28,height:14)] {
                    do {
                        _=try read(pix,size:[400,400],web:web,marker:invalid)
                        exit(7)
                    } catch Refused.input {}
                }
                print("Scoped synthetic pixel tests pass; no window queried or captured.")
            default: throw Refused.input
            }
        } catch let reason as OwnerRefusal {
            FileHandle.standardError.write(Data((reason.rawValue + "\n").utf8))
            exit(64)
        } catch { FileHandle.standardError.write(Data("owned window facts refused\n".utf8)); exit(64) }
    }
}
