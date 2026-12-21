// Search and scan processing adapted from Mahasibi ArchiveService.
import Foundation
import PDFKit
import Vision
import Accelerate
import ImageIO
struct AdasaArchiveFailure:LocalizedError {
    let message:String
    init(_ text:String){message=text}
    var errorDescription:String?{message}
}

nonisolated enum AdasaArabicText {
    /// يوحّد الكتابة العربية حتى يطابق البحث "احمد" مع "أحمد" و"فاطمة" مع "فاطمه".
    static func normalize(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x064B...0x065F, 0x0670, 0x0640: continue          // التشكيل والتطويل
            case 0x0622, 0x0623, 0x0625, 0x0671: out.append("ا")    // آ أ إ ٱ
            case 0x0629: out.append("ه")                            // ة
            case 0x0649, 0x0626: out.append("ي")                    // ى ئ
            case 0x0624: out.append("و")                            // ؤ
            default: out.append(scalar)
            }
        }
        return String(out)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// الأرقام الهندية (٠١٢) والفارسية ← لاتينية، لمطابقة البحث بالأرقام.
    static func latinDigits(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { s in
            switch s.value {
            case 0x0660...0x0669: Unicode.Scalar(s.value - 0x0660 + 48)!
            case 0x06F0...0x06F9: Unicode.Scalar(s.value - 0x06F0 + 48)!
            default: s
            }
        }))
    }

}
enum AdasaArchiveText {
    struct Query {
        let terms:[Data]
        let sameRow:Bool
        let repeated:[(Data,Int)]
        init(_ words:[String]) {
            terms=words.map { Data($0.utf8) }
            sameRow=words.count>1 && words.allSatisfy { term in
                term.unicodeScalars.allSatisfy { (0x0600...0x06ff).contains($0.value) }
            }
            repeated=Dictionary(grouping:terms,by:{$0}).compactMap { key,values in
                values.count>1 ? (key,values.count):nil
            }
        }

        func matches(_ key:Data)->Bool {
            guard terms.allSatisfy({key.range(of:$0) != nil}) else{return false}
            guard sameRow else{return true}
            return key.split(separator:10).contains { line in
                guard terms.allSatisfy({line.range(of:$0) != nil}) else{return false}
                for (word,count) in repeated {
                    var start=line.startIndex
                    for _ in 0..<count {
                        guard let hit=line.range(of:word,in:start..<line.endIndex) else{return false}
                        start=hit.upperBound
                    }
                }
                return true
            }
        }
    }
    static func fold(_ value:String)->String {
        let normalized=AdasaArabicText.normalize(AdasaArabicText.latinDigits(value.precomposedStringWithCompatibilityMapping))
        return String(normalized.filter{$0.isLetter || $0.isNumber})
    }
    static func terms(_ query:String)->[String] {
        query.split(whereSeparator:\.isWhitespace).map{fold(String($0))}.filter{!$0.isEmpty}
    }
}

// Measure a small luminance image. Ink projects onto fewer horizontal rows
// when the baseline is level. Bound the work even for photos and noisy scans.
struct AdasaArchiveScan {
    let angle:Double
    let weak:Bool
    let ink:Double
    private let shadow:Int
    private let highlight:Int

    init?(_ image:CGImage) {
        let w=image.width/2,h=image.height/2
        guard w>12,h>12,let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
            let pixels=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return nil}
        ctx.interpolationQuality = .medium
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        var points=[(Int,Int)](), edges=0, strong=0
        var tones=[Int](repeating:0,count:256)
        for y in 4..<(h-4) {
            for x in 4..<(w-4) {
                let i=y*w+x, v=Int(pixels[i])
                tones[v]+=1
                guard v<205 else{continue}
                let delta=max(Int(pixels[i-w]),Int(pixels[i-1]))-v
                if delta>38 {
                    edges+=1
                    if delta>125 {strong+=1}
                    if points.count<160_000 {points.append((x-w/2,y))}
                }
            }
        }
        var total=0, black=0
        for i in tones.indices {
            total+=tones[i]
            if total>w*h/1000 {black=i;break}
        }
        // Stretch faint ink against the measured paper tone, without binarizing the strokes.
        let paper=tones.indices.max(by:{tones[$0]<tones[$1]}) ?? 255
        shadow=min(180,max(55,black+12))
        highlight=max(shadow+55,min(245,paper-20))
        let sharp=Double(strong)/Double(max(1,edges))
        ink=Double(edges)/Double(w*h)
        var best=0.0
        if points.count>160 && ink<0.14 {
            let step=max(1,points.count/10000)
            var bins=[Int](repeating:0,count:h+w/4+8)
            func score(_ degrees:Double)->Int {
                let slope=tan(degrees * .pi/180)
                bins.withUnsafeMutableBufferPointer { $0.update(repeating:0) }
                var sum=0
                for i in stride(from:0,to:points.count,by:step) {
                    let (x,y)=points[i]
                    let bin=y+w/8+Int((Double(x)*slope).rounded())
                    sum+=bins[bin]
                    bins[bin]+=1
                }
                return sum
            }
            let level=score(0)
            var peak=level
            for n in -12...12 {
                let a=Double(n)*0.5, s=score(a)
                if s>peak {best=a;peak=s}
            }
            let coarse=best
            for n in -4...4 {
                let a=coarse+Double(n)*0.1, s=score(a)
                if s>peak {best=a;peak=s}
            }
            if abs(best)<0.3 || Double(peak)<Double(level)*1.06 {best=0}
        }
        angle=best
        weak = best != 0 || (edges>100 && (sharp<0.12 || black>95))
    }

    func enhanced(_ image:CGImage)->(CGImage,CGAffineTransform)? {
        let w=image.width,h=image.height
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
            let bytes=ctx.data else{return nil}
        let rect=CGRect(x:0,y:0,width:w,height:h)
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(rect)
        ctx.translateBy(x:rect.midX,y:rect.midY)
        ctx.rotate(by:-angle * .pi/180)
        let scale=1/(cos(abs(angle) * .pi/180)+sin(abs(angle) * .pi/180)*max(rect.width/rect.height,rect.height/rect.width))
        ctx.scaleBy(x:scale,y:scale)
        ctx.translateBy(x:-rect.midX,y:-rect.midY)
        ctx.interpolationQuality = .high
        ctx.draw(image,in:rect)
        guard let out=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
            let result=out.data else{return nil}
        var src=vImage_Buffer(data:bytes,height:UInt(h),width:UInt(w),rowBytes:w)
        var dest=vImage_Buffer(data:result,height:UInt(h),width:UInt(w),rowBytes:w)
        let kernel:[Int16]=[0,-1,0,-1,7,-1,0,-1,0]
        guard vImageConvolve_Planar8(&src,&dest,nil,0,0,kernel,3,3,3,255,vImage_Flags(kvImageEdgeExtend))==kvImageNoError else{return nil}
        let lookup=(0...255).map { UInt8(clamping:($0-shadow)*255/(highlight-shadow)) }
        guard vImageTableLookUp_Planar8(&dest,&dest,lookup,vImage_Flags(kvImageNoFlags))==kvImageNoError else{return nil}
        return out.makeImage().map { ($0,ctx.ctm.inverted()) }
    }
}

struct AdasaRecognitionFailure: LocalizedError {
    var errorDescription: String? { "تعذّر تشغيل قراءة النصوص. اضغط تحديث الفهرس لإعادة المحاولة." }
}

final class AdasaReader {
    // A single reader belongs to one serial scan. Retry acceleration next scan.
    private(set) var usingCPU = false
    func recognizeText(_ image:CGImage, languages:[String], correct:Bool, minimum:Float?=nil) throws -> [VNRecognizedTextObservation] {
        func run(cpu:Bool) throws -> [VNRecognizedTextObservation] {
            try Task.checkCancellation()
            let request=VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages=languages
            request.usesLanguageCorrection=correct
            if let minimum{ request.minimumTextHeight=minimum }
            if cpu {
                for (stage,devices) in try request.supportedComputeStageDevices {
                    for device in devices {
                        if case .cpu = device { request.setComputeDevice(device,for:stage); break }
                    }
                }
            }
            try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
            return request.results ?? []
        }
        if !usingCPU {
            do { return try run(cpu:false) }
            catch { try Task.checkCancellation() }
        }
        do {
            let observations=try run(cpu:true)
            usingCPU=true
            return observations
        } catch {
            try Task.checkCancellation()
            throw AdasaRecognitionFailure()
        }
    }

 let languages:[String]
 init(){
        let supported=(try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        languages=[supported.first{$0.hasPrefix("ar-")},"en-US"].compactMap{$0}
 }
    // A header can accompany a scan. Treat images, forms, inline images and
    // uncertain content as visual, even when PDFKit also finds text.
    static func needsRecognition(_ page:PDFPage,embedded:String)->Bool{
        guard embedded.contains(where:{$0.isLetter || $0.isNumber}),!embedded.contains("�"),
              let ref=page.pageRef,let table=CGPDFOperatorTableCreate() else{return true}
        defer{CGPDFOperatorTableRelease(table)}
        for op in ["Do","BI","ID","sh","c","v","y"]{
            CGPDFOperatorTableSetCallback(table,op){_,info in
                info?.assumingMemoryBound(to:Bool.self).pointee=true
            }
        }
        let content=CGPDFContentStreamCreateWithPage(ref)
        defer{CGPDFContentStreamRelease(content)}
        var visual=false
        return withUnsafeMutablePointer(to:&visual){flag in
            let scanner=CGPDFScannerCreate(content,table,flag)
            defer{CGPDFScannerRelease(scanner)}
            return !CGPDFScannerScan(scanner) || flag.pointee
        }
    }
    static func raster(_ page:PDFPage)throws->(CGImage,CGAffineTransform) {
        guard let ref=page.pageRef else{throw AdasaArchiveFailure("تعذّرت قراءة الصفحة")}
        let size=ref.getBoxRect(.cropBox).size
        guard size.width.isFinite,size.height.isFinite,size.width>0,size.height>0 else{throw AdasaArchiveFailure("أبعاد غير صالحة")}
        let rotated=ref.rotationAngle % 180 != 0
        let scale=2400/max(size.width,size.height)
        guard scale.isFinite,scale>0 else{throw AdasaArchiveFailure("تعذّرت قراءة الصفحة")}
        let w=Int((rotated ? size.height:size.width)*scale),h=Int((rotated ? size.width:size.height)*scale)
        guard w>0,h>0,let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{throw AdasaArchiveFailure("تعذّرت قراءة الصفحة")}
        let rect=CGRect(x:0,y:0,width:w,height:h)
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(rect)
        // CGPDFPage may centre at 1:1 instead of enlarging a small crop box.
        // Apply the pixel scale explicitly and leave rotation and offsets to Quartz.
        let native=CGRect(x:0,y:0,width:rotated ? size.height:size.width,height:rotated ? size.width:size.height)
        ctx.scaleBy(x:rect.width/native.width,y:rect.height/native.height)
        ctx.concatenate(ref.getDrawingTransform(.cropBox,rect:native,rotate:0,preserveAspectRatio:true))
        ctx.drawPDFPage(ref)
        for note in page.annotations where note.shouldDisplay && note.type==PDFAnnotationSubtype.ink.rawValue {
            ctx.saveGState()
            note.draw(with:.cropBox,in:ctx)
            ctx.restoreGState()
        }
        guard let image=ctx.makeImage() else{throw AdasaArchiveFailure("تعذّرت قراءة الصفحة")}
        return (image,ctx.ctm)
    }
    static func photo(_ source:CGImageSource,_ i:Int)throws->CGImage {
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2400]
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,i,options as CFDictionary) else{throw AdasaArchiveFailure("تعذّرت قراءة الصورة")}
        return image
    }
    func vision(_ image:CGImage,variants:Bool,undo:CGAffineTransform = .identity,correct:Bool=true,language:String?=nil)throws->[AdasaLine]{
        var lines=[AdasaLine]()
        for observation in try recognizeText(image,languages:language.map{[$0]} ?? languages,correct:correct) {
            try Task.checkCancellation()
            let candidates=observation.topCandidates(variants ? 3:1)
            guard let best=candidates.first else{continue}
            for candidate in candidates {
                if candidate !== best {
                    let a=best.string,b=candidate.string
                    guard candidate.confidence >= best.confidence*0.8,a.count==b.count else{continue}
                    let edits=zip(a,b).filter{$0 != $1}
                    guard edits.count==1,let pair=edits.first,[pair.0,pair.1].allSatisfy({$0.isLetter && $0.unicodeScalars.allSatisfy{(0x0600...0x06ff).contains($0.value)}}) else{continue}
                }
                let string=candidate.string
                var words=[AdasaWord]()
                for part in string.split(whereSeparator:{$0.isWhitespace}){
                    let box=(try? candidate.boundingBox(for:part.startIndex..<part.endIndex))?.boundingBox ?? observation.boundingBox
                    let pixel=VNImageRectForNormalizedRect(box,image.width,image.height)
                    words.append(AdasaWord(text:String(part),rect:pixel.applying(undo)))
                }
                if !words.isEmpty{lines.append(AdasaLine(words:words))}
            }
        }
        return lines
    }
    func recognize(_ image:CGImage)throws->[AdasaLine] {
        try Task.checkCancellation()
        let scan=AdasaArchiveScan(image)
        var lines=try autoreleasepool{try vision(image,variants:scan?.weak==true)}
        if let scan,scan.weak || (lines.isEmpty && scan.ink>0.0001){
        try Task.checkCancellation()
        if let (enhanced,undo)=scan.enhanced(image),let extra=try? vision(enhanced,variants:true,undo:undo){
            var known=Set(lines.map(\.key))
            lines += extra.filter{known.insert($0.key).inserted}
        }
        }
        if let ink=try? readInk(image,lines:lines){lines += ink}
        return lines
    }
    func pdfLines(_ page:PDFPage)throws->[AdasaLine]{
        let text=page.string ?? ""
        var lines=[AdasaLine]()
        if !text.isEmpty,let ref=page.pageRef {
            let s=ref.getBoxRect(.cropBox).size
            let scale=2400/max(s.width,s.height)
            guard scale.isFinite,scale>0,s.width>0,s.height>0 else{throw AdasaArchiveFailure("أبعاد غير صالحة")}
            let rect=CGRect(x:0,y:0,width:Int((ref.rotationAngle%180==0 ? s.width:s.height)*scale),height:Int((ref.rotationAngle%180==0 ? s.height:s.width)*scale))
            let transform=ref.getDrawingTransform(.cropBox,rect:rect,rotate:0,preserveAspectRatio:false)
            for line in text.split(whereSeparator:\.isNewline){
                let words=line.split(whereSeparator:{$0.isWhitespace}).map{ word -> AdasaWord in
                    let range=NSRange(word.startIndex..<word.endIndex,in:text)
                    let rect=NSMaxRange(range)<=page.numberOfCharacters ? page.selection(for:range)?.bounds(for:page) : nil
                    return AdasaWord(text:String(word),rect:(rect ?? .zero).applying(transform))
                }
                lines.append(AdasaLine(words:words))
                if line.unicodeScalars.contains(where:{(0xfb50...0xfdff).contains($0.value) || (0xfe70...0xfefc).contains($0.value)}){
                    lines.append(AdasaLine(words:words.reversed().map{AdasaWord(text:String($0.text.precomposedStringWithCompatibilityMapping.reversed()),rect:$0.rect)}))
                }
            }
        }
        if Self.needsRecognition(page,embedded:text) || page.annotations.contains(where:{$0.type==PDFAnnotationSubtype.ink.rawValue}){
            let image=try Self.raster(page).0
            let extra=try recognize(image)
            let key=AdasaArchiveText.fold(text)
            lines += extra.filter{!key.contains($0.key)}
        }
        return lines
    }
    func pages(_ url:URL,_ store:(Int,[AdasaLine]) throws ->Void)throws{
        if url.pathExtension.lowercased()=="pdf"{
            guard let doc=PDFDocument(url:url),!doc.isLocked,doc.pageCount>0 else{throw AdasaArchiveFailure("ملف PDF مقفل أو غير صالح")}
            for i in 0..<doc.pageCount{
                try Task.checkCancellation()
                try autoreleasepool{
                    guard let page=doc.page(at:i) else{throw AdasaArchiveFailure("صفحة غير متاحة")}
                    try store(i,pdfLines(page))
                }
            }
        }else{
            guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),CGImageSourceGetCount(src)>0 else{throw AdasaArchiveFailure("صورة غير صالحة")}
            let count=["tif","tiff"].contains(url.pathExtension.lowercased()) ? CGImageSourceGetCount(src):1
            for i in 0..<count {
                try autoreleasepool{try store(i,recognize(Self.photo(src,i)))}
            }
        }
    }
    static func preview(_ url:URL,_ page:Int)throws->CGImage {
        if url.pathExtension.lowercased()=="pdf",let doc=PDFDocument(url:url),let p=doc.page(at:page){return try raster(p).0}
        guard let src=CGImageSourceCreateWithURL(url as CFURL,nil) else{throw AdasaArchiveFailure("تعذّرت المعاينة")}
        return try photo(src,page)
    }
}
struct AdasaWord:Codable {
    let text:String,rect:CGRect
    init(text:String,rect:CGRect){self.text=text;self.rect=rect.integral}
    func encode(to encoder:Encoder)throws{
        var c=encoder.unkeyedContainer()
        try c.encode(text)
        for v in [rect.origin.x,rect.origin.y,rect.width,rect.height]{try c.encode(v)}
    }
    init(from decoder:Decoder)throws{
        var c=try decoder.unkeyedContainer()
        text=try c.decode(String.self)
        rect=try CGRect(x:c.decode(CGFloat.self),y:c.decode(CGFloat.self),width:c.decode(CGFloat.self),height:c.decode(CGFloat.self))
    }
}
struct AdasaLine:Codable {
    let words:[AdasaWord]
    var possible:Bool?=nil
    var text:String{words.map(\.text).joined(separator:" ")}
    var key:String{AdasaArchiveText.fold(text)}
    func ranges(_ terms:[String])->[CGRect]{
        let parts=words.map{AdasaArchiveText.fold($0.text)}
        let key=parts.joined() as NSString
        var matches=[CGRect]()
        for term in terms where !term.isEmpty{
            var start=0
            while start<key.length {
                let r=key.range(of:term,options:.literal,range:NSRange(location:start,length:key.length-start))
                if r.location==NSNotFound{break}
                var offset=0,box=CGRect.null
                for (i,p) in parts.enumerated(){
                    let n=p.utf16.count
                    if offset<NSMaxRange(r),offset+n>r.location,!words[i].rect.isEmpty{box=box.union(words[i].rect)}
                    offset+=n
                }
                if !box.isNull{matches.append(box)}
                start=NSMaxRange(r)
            }
        }
        return matches
    }
}
