import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo

enum ScoreError: Error, Equatable {
    case geometry, unknownOrUnsupportedColor, inaccessibleBuffer, imageBuild, canonicalRaster
}
struct RGB: Equatable {
    let r,g,b: Int
    init(_ r:Int,_ g:Int,_ b:Int) { self.r=r; self.g=g; self.b=b }
}
struct Patch {
    let name: String
    let box: CGRect
    let candidates: [RGB]
    let minFraction: Double
}
struct Count: Equatable, Codable {
    let name: String
    let matches: [Int]
    let total: Int
    let minimum: Int
    var one: Int? {
        let accepted=matches.indices.filter{ matches[$0] >= minimum }
        return accepted.count == 1 ? accepted[0] : nil
    }
}
enum ForegroundReason:String, Codable {
    case provenBackgroundReplacement, matchingArtwork, referenceNotUniform, incompleteOrUnexpectedArtwork
}
struct ForegroundProof: Codable, Equatable {
    let reason:ForegroundReason
    let guardedPixels, exactBackground, notOpaque, outsideArtworkNonBackground:Int
    let solidMatches,solidTotals:[Int]
    let textWhite,textNonBackground,textUnexpected,textArea:Int
    var state:MarkState {
        switch reason {
        case .provenBackgroundReplacement:return .absent
        case .matchingArtwork:return .shown
        default:return .ambiguous
        }
    }
}
struct Scores: Equatable {
    let counts: [Count]
    let proof: ForegroundProof
    var phase: Int? { counts[0].one.map{$0 - 1} }
    var nonce: Int? { counts[1].one }
    var nativeAndMetal: Bool { counts[2...4].allSatisfy{$0.one == 0} }
    var backdrop: Bool { counts[5].one == 0 }
    var foreground: MarkState {
        if !backdrop || !nativeAndMetal { return .ambiguous }
        return proof.state
    }
}
struct FixedLayout {
    // Existing tested baseline marker boxes relative to fixture content, plus two
    // new nonoverlapping AppKit patches. One offset, committed from the same
    // validated window geometry, applies to both SCStream and one-shot.
    static let phasePalette: [RGB]=[
        .init(192,24,22), .init(22,56,208), .init(127,9,214), .init(24,208,157), .init(252,242,168)
    ]
    static let noncePalette: [RGB]=[.init(240,80,50), .init(60,165,210)]
    let dx,dy: Double
    init(dx:Double,dy:Double) throws {
        guard dx.isFinite,dy.isFinite,(-1...1).contains(dx),(0...48).contains(dy) else { throw ScoreError.geometry }
        self.dx=dx;self.dy=dy
    }
    var patches:[Patch] {
        func patch(_ name:String,_ x:Double,_ y:Double,_ w:Double,_ h:Double,
                   _ expected:[RGB],_ fraction:Double=0.90) -> Patch {
            Patch(name:name, box:CGRect(x:x+dx,y:y+dy,width:w,height:h),candidates:expected,minFraction:fraction)
        }
        return [
            patch("native phase",218,68,12,16, Self.phasePalette),
            patch("native nonce",242,68,12,16, Self.noncePalette),
            patch("AppKit opaque",46,62,100,35,[.init(255,128,0)]),
            patch("AppKit text",36,12,208,26,[.init(255,255,255)],0.025),
            patch("Metal opaque",366,55,135,36,[.init(0,255,255)]),
            patch("WebKit background",500,260,50,35,[.init(20,45,100)]),
            patch("WebKit magenta",54,182,70,38,[.init(255,0,255)]),
            patch("WebKit green",190,182,70,38,[.init(0,255,0)]),
            patch("WebKit text",44,258,310,47,[.init(255,255,255)],0.025)
        ]
    }
}

func exactWindowScale(_ w:Int,_ h:Int) throws -> Int {
    switch (w,h) {
    case (640,392):return 1
    case (1280,784):return 2
    default:throw ScoreError.geometry
    }
}

// Both input paths below converge here. Pixel bytes only exist in bounded memory;
// callers receive immutable counts/classifications, never a raster or coordinates
// from desktop windows. The alpha/tolerance/orientation match the prior CI scorer.
func scoreCanonical(_ image:CGImage, layout:FixedLayout) throws -> Scores {
    let scale=Double(try exactWindowScale(image.width,image.height))
    return try withCanonicalRaster(image,scale:scale) { raster in
        try Scores(counts:measureCanonical(raster,patches:layout.patches),
                   proof:checkArtwork(raster,layout:layout))
    }
}

func wkPaintPositive(_ image:CGImage) throws -> Bool {
    let scale:Double
    switch (image.width,image.height) {
    case (600,180): scale=1
    case (1200,360): scale=2
    default: throw ScoreError.geometry
    }
    let base=try FixedLayout(dx:0,dy:0)
    let local=base.patches[5...8].map { p in
        Patch(name:p.name,box:p.box.offsetBy(dx:-20,dy:-150),
              candidates:p.candidates,minFraction:p.minFraction)
    }
    // Independent software-paint control stays separate from the external
    // display-fidelity/strict background-replacement verdict.
    return try withCanonicalRaster(image,scale:scale) {
        try measureCanonical($0,patches:local).allSatisfy { $0.one==0 }
    }
}

private struct Bounds {
    let x0,y0,x1,y1:Int
    var count:Int {(x1-x0)*(y1-y0)}
    func contains(_ x:Int,_ y:Int)->Bool { x>=x0 && x<x1 && y>=y0 && y<y1 }
}
private struct RasterScope {
    let w,h:Int
    let scale:Double
    let bytes:UnsafePointer<UInt8>
    func bounds(_ box:CGRect) throws -> Bounds {
        let x0=Int(ceil(box.minX*scale)),x1=Int(floor(box.maxX*scale))
        let y0=Int(ceil(box.minY*scale)),y1=Int(floor(box.maxY*scale))
        guard x0>=0,x0<x1,x1<=w,y0>=0,y0<y1,y1<=h else {throw ScoreError.geometry}
        return Bounds(x0:x0,y0:y0,x1:x1,y1:y1)
    }
    func components(_ x:Int,_ y:Int)->(RGB,Int) {
        let i=4*(y*w+x)
        return (RGB(Int(bytes[i]),Int(bytes[i+1]),Int(bytes[i+2])),Int(bytes[i+3]))
    }
}
private extension RGB {
    func near(_ b:RGB,tolerance:Int)->Bool {
        abs(r-b.r)<=tolerance && abs(g-b.g)<=tolerance && abs(self.b-b.b)<=tolerance
    }
    func consistentWithWhiteOver(_ background:RGB)->Bool {
        // Antialiased software text may be between baseline blue and white.
        // Reject chromatic additions outside a deliberately bounded envelope.
        let t=[Double(r-background.r)/Double(255-background.r),
               Double(g-background.g)/Double(255-background.g),
               Double(b-background.b)/Double(255-background.b)]
        return t.allSatisfy{(-0.03...1.03).contains($0)} && (t.max()! - t.min()!)<=0.12
    }
}
private func withCanonicalRaster<T>(_ image:CGImage,scale:Double,
                                   read:(RasterScope)throws -> T) throws -> T {
    let w=image.width,h=image.height
    guard image.colorSpace != nil else { throw ScoreError.unknownOrUnsupportedColor }
    guard let sRGB=CGColorSpace(name:CGColorSpace.sRGB),
          let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:sRGB,
                         bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
          let bytes=c.data?.assumingMemoryBound(to:UInt8.self) else { throw ScoreError.canonicalRaster }
    c.setBlendMode(.copy); c.interpolationQuality = .none
    c.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
    return try withExtendedLifetime(c) { try read(RasterScope(w:w,h:h,scale:scale,bytes:UnsafePointer(bytes))) }
}
private func measureCanonical(_ r:RasterScope,patches:[Patch]) throws -> [Count] {
    return try patches.map { p in
        let b=try r.bounds(p.box),total=b.count
        var n=Array(repeating:0,count:p.candidates.count)
        for y in b.y0..<b.y1 { for x in b.x0..<b.x1 {
            let (c,alpha)=r.components(x,y)
            guard alpha>=250 else { continue }
            for (index,expected) in p.candidates.enumerated() where c.near(expected,tolerance:24) {
                n[index]+=1
            }
        }}
        return Count(name:p.name,matches:n,total:total,minimum:Int(ceil(Double(total)*p.minFraction)))
    }
}

private func checkArtwork(_ raster:RasterScope,layout:FixedLayout) throws -> ForegroundProof {
    // The exact DOM bounds are attested separately in OwnedFixture. Sample the
    // complete owned viewport interior, not only a sparse set of color ROIs;
    // the two-point guard excludes the compositing edge, not any artwork.
    func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double) throws -> Bounds {
        try raster.bounds(CGRect(x:x+layout.dx,y:y+layout.dy,width:w,height:h))
    }
    let view=try rect(22,152,596,176)
    let neutral=try rect(500,260,50,35)
    let text=try rect(44,257,310,49)
    let solids=[try rect(44,172,105,62),try rect(180,172,105,62)]
    let checks=[try rect(46,174,101,58),try rect(182,174,101,58)]
    let target=[RGB(255,0,255),RGB(0,255,0)]
    let solidTotals=checks.map(\.count)
    let (background,refAlpha)=raster.components(neutral.x0,neutral.y0)
    var referenceUniform=refAlpha==255 && background.near(RGB(20,45,100),tolerance:8)
    for y in neutral.y0..<neutral.y1 { for x in neutral.x0..<neutral.x1 {
        let (c,a)=raster.components(x,y)
        if a != 255 || c != background { referenceUniform=false }
    }}
    guard referenceUniform else {
        return ForegroundProof(reason:.referenceNotUniform,guardedPixels:view.count,exactBackground:0,notOpaque:0,
          outsideArtworkNonBackground:0,solidMatches:[0,0],solidTotals:solidTotals,textWhite:0,
          textNonBackground:0,textUnexpected:0,textArea:text.count)
    }
    var backgroundCount=0,notOpaque=0,outside=0,matches=[0,0],white=0,textOther=0,textUnexpected=0
    let whiteColor=RGB(255,255,255)
    for y in view.y0..<view.y1 { for x in view.x0..<view.x1 {
        let (c,alpha)=raster.components(x,y)
        if alpha != 255 {notOpaque+=1;continue}
        if c==background {backgroundCount+=1;continue}
        for (index,bounds) in checks.enumerated()
        where bounds.contains(x,y) && c.near(target[index],tolerance:24) { matches[index]+=1 }
        if text.contains(x,y) {
            textOther+=1
            if c.near(whiteColor,tolerance:24) {white+=1}
            else if !c.consistentWithWhiteOver(background) {textUnexpected+=1}
        } else if !solids.contains(where:{$0.contains(x,y)}) {
            outside+=1
        }
    }}
    let reason:ForegroundReason
    if notOpaque==0 && backgroundCount==view.count {
        reason = .provenBackgroundReplacement
    } else if notOpaque==0 && outside==0 && textUnexpected==0 &&
        zip(matches,solidTotals).allSatisfy({$0.0 == $0.1}) &&
        white*1000 >= 25*text.count && white*100 <= 35*text.count &&
        textOther >= white && textOther*100 <= 45*text.count {
        reason = .matchingArtwork
    } else {
        reason = .incompleteOrUnexpectedArtwork
    }
    return ForegroundProof(reason:reason,guardedPixels:view.count,exactBackground:backgroundCount,notOpaque:notOpaque,
      outsideArtworkNonBackground:outside,solidMatches:matches,solidTotals:solidTotals,textWhite:white,textNonBackground:textOther,
      textUnexpected:textUnexpected,textArea:text.count)
}

func scoreOneShot(_ image:CGImage,layout:FixedLayout) throws -> Scores {
    try scoreCanonical(image,layout:layout)
}

// Approved wrapper must check exact stream instance/output type and owned window
// identity before calling this; callback-only input has no window identity itself.
@available(macOS 15.0, *)
func scoreStream(_ sample:CMSampleBuffer,expectedW:Int,expectedH:Int,layout:FixedLayout) throws -> Scores {
    try scoreStreamTimed(sample,expectedW:expectedW,expectedH:expectedH,layout:layout).1
}
@available(macOS 15.0, *)
func scoreStreamTimed(_ sample:CMSampleBuffer,expectedW:Int,expectedH:Int,layout:FixedLayout) throws -> (UInt64,Scores) {
    let f=try qualifyOwnFrame(sample,expectedW:expectedW,expectedH:expectedH)
    return try (f.tick,scoreBGRA(f.buffer,layout:layout))
}

func scoreBGRA(_ pb:CVPixelBuffer,layout:FixedLayout) throws -> Scores {
    let w=CVPixelBufferGetWidth(pb),h=CVPixelBufferGetHeight(pb)
    _=try exactWindowScale(w,h)
    let row=CVPixelBufferGetBytesPerRow(pb)
    guard !CVPixelBufferIsPlanar(pb),CVPixelBufferGetPixelFormatType(pb)==kCVPixelFormatType_32BGRA,
          row>=w*4,row<=w*4+4096,row*h<=8*1024*1024,
          CVPixelBufferGetDataSize(pb)>=row*h else { throw ScoreError.inaccessibleBuffer }
    // A configuration request is not proof of the output profile. Unknown or
    // non-SDR/sRGB input is fail-closed instead of treating unexpected channel
    // transforms as disappearance. The one-shot CGContext converts from its
    // tagged source profile into the exact same sRGB RGBA scoring space.
    let canonicalMetadata = CVBufferHasAttachment(pb,kCVImageBufferCGColorSpaceKey) ||
        CVBufferHasAttachment(pb,kCVImageBufferICCProfileKey) ||
        (CVBufferHasAttachment(pb,kCVImageBufferColorPrimariesKey) &&
         CVBufferHasAttachment(pb,kCVImageBufferTransferFunctionKey) &&
         CVBufferHasAttachment(pb,kCVImageBufferYCbCrMatrixKey))
    guard canonicalMetadata,let cs=CVImageBufferGetColorSpace(pb)?.takeUnretainedValue(),let colorName=cs.name,
          (colorName as String)==(CGColorSpace.sRGB as String) else { throw ScoreError.unknownOrUnsupportedColor }
    guard CVPixelBufferLockBaseAddress(pb,.readOnly)==kCVReturnSuccess else { throw ScoreError.inaccessibleBuffer }
    defer { CVPixelBufferUnlockBaseAddress(pb,.readOnly) }
    guard let raw=CVPixelBufferGetBaseAddress(pb) else { throw ScoreError.inaccessibleBuffer }
    // One temporary bounded byte copy, strictly local to this callback. Byte
    // order little + alpha first defines BGRA; both branches render the exact
    // same canonical top-left, non-scaled RGBA target before comparing.
    guard let source=CGDataProvider(data:Data(bytes:raw,count:row*h) as CFData),
          let image=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:row,
                            space:cs,bitmapInfo:CGBitmapInfo(rawValue:CGBitmapInfo.byteOrder32Little.rawValue |
                                                           CGImageAlphaInfo.premultipliedFirst.rawValue),
                            provider:source,decode:nil,shouldInterpolate:false,intent:.defaultIntent)
    else { throw ScoreError.imageBuild }
    return try scoreCanonical(image,layout:layout)
}
