import Foundation
import PDFKit
import CryptoKit
import Vision
import Accelerate

// نفس معالجة الصفحات المعتمدة في macOS/Sources/ArchiveService.swift.
nonisolated private struct ArchivePageText:Codable,Sendable {
    var text:String
    var alternatives:String = ""
}

nonisolated private struct ArchiveVision {
    private static let languages: [String] = {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        return [supported.first { $0.hasPrefix("ar-") }, "en-US"].compactMap { $0 }
    }()

    // A header can accompany a scan. Treat images, forms, inline images and
    // uncertain content as visual, even when PDFKit also finds text.
    static func needsRecognition(_ page:PDFPage,embedded:String)->Bool{
        guard embedded.contains(where:{$0.isLetter || $0.isNumber}),!embedded.contains("�"),
              let ref=page.pageRef,let table=CGPDFOperatorTableCreate() else{return true}
        defer{CGPDFOperatorTableRelease(table)}
        for op in ["Do","BI","ID","EI","sh","c","v","y"]{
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
    func recognizePage(_ page:PDFPage, region:CGRect? = nil)throws->ArchivePageText {
        guard let ref=page.pageRef else{throw OfficialBookError.damagedPDF}
        let size=ref.getBoxRect(.cropBox).size
        let rotated=ref.rotationAngle % 180 != 0
        let scale=2400/max(size.width,size.height)
        guard scale.isFinite,scale>0 else{throw OfficialBookError.damagedPDF}
        let w=Int((rotated ? size.height:size.width)*scale),h=Int((rotated ? size.width:size.height)*scale)
        guard w>0,h>0,let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{throw OfficialBookError.damagedPDF}
        let rect=CGRect(x:0,y:0,width:w,height:h)
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(rect)
        // CGPDFPage may centre at 1:1 instead of enlarging a small crop box.
        // Apply the pixel scale explicitly and leave rotation and offsets to Quartz.
        let native=CGRect(x:0,y:0,width:rotated ? size.height:size.width,height:rotated ? size.width:size.height)
        ctx.scaleBy(x:rect.width/native.width,y:rect.height/native.height)
        ctx.concatenate(ref.getDrawingTransform(.cropBox,rect:native,rotate:0,preserveAspectRatio:true))
        let transform = ctx.ctm
        ctx.drawPDFPage(ref)
        guard let image=ctx.makeImage() else{throw OfficialBookError.damagedPDF}
        try Task.checkCancellation()
        if let region {
            let box = region.applying(transform).integral.intersection(rect)
            guard !box.isEmpty, let crop = image.cropping(to:CGRect(
                x:box.minX,y:rect.height-box.maxY,width:box.width,height:box.height
            )) else { return ArchivePageText(text:"") }
            return try read(crop,variants:false)
        }
        let scan=ArchiveScan(image)
        let first=try autoreleasepool {try read(image,variants:scan?.weak==true, references:page.string?.contains(where: { $0.isNumber }) != true)}
        guard let scan,scan.weak || (first.text.isEmpty && scan.ink>0.0001) else{return first}
        try Task.checkCancellation()
        guard let enhanced=scan.enhanced(image),let retry=try? read(enhanced,variants:true) else{return first}
        if first.text.isEmpty {return retry}
        var known=Set(first.text.split(separator:"\n").map{ ArchivePageIndex.fold(String($0)) })
        var alternatives=[String]()
        for source in [retry.text,first.alternatives,retry.alternatives] {
            for line in source.split(separator:"\n") where known.insert(ArchivePageIndex.fold(String(line))).inserted {
                alternatives.append(String(line))
            }
        }
        return ArchivePageText(text:first.text,alternatives:alternatives.joined(separator:"\n"))
    }

    // Like Adasa on Mac: isolate only a header reference, never alter primary OCR.
    private func referenceNumbers(_ image: CGImage, _ observations: [VNRecognizedTextObservation]) throws -> [String] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        var anchors = [CGRect](), occupied = [CGRect]()
        for observation in observations where observation.boundingBox.midY > 0.48 {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            for part in text.split(whereSeparator: { $0.isWhitespace }) {
                let key = ArchivePageIndex.fold(String(part))
                let anchor = ["العدد","الرقم","عدد","رقم"].contains(key)
                guard anchor || key.contains(where: { $0.isNumber }) else { continue }
                let box = (try? candidate.boundingBox(for: part.startIndex..<part.endIndex))?.boundingBox ?? observation.boundingBox
                let rect = box.applying(CGAffineTransform(scaleX: width, y: height))
                if anchor && rect.midY > height * 0.52 { anchors.append(rect.integral) }
                else { occupied.append(rect) }
            }
        }
        var guesses = [String]()
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        for anchor in anchors.prefix(2) {
            try Task.checkCancellation()
            let h = max(height * 0.014, anchor.height), span = min(h * 14, width * 0.52)
            let field = CGRect(x: anchor.minX - span, y: anchor.midY - h * 1.04,
                               width: span, height: h * 2.08).integral.intersection(canvas)
            guard field.width > h * 2, !occupied.contains(where: { field.contains(CGPoint(x: $0.midX, y: $0.midY)) }) else { continue }
            let crop = CGRect(x: field.minX, y: height - field.maxY, width: field.width, height: field.height)
            guard let fragment = image.cropping(to: crop), let prepared = ReferenceInk.blueLayer(fragment) ?? Self.darkInk(fragment) else { continue }
            for languages in Self.languages.count > 1 ? [Self.languages, ["en-US"]] : [Self.languages] {
                try Task.checkCancellation()
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = languages
                request.usesLanguageCorrection = false
                request.minimumTextHeight = 0.06
                try VNImageRequestHandler(cgImage: prepared, options: [:]).perform([request])
                let numbers = (request.results ?? []).compactMap { observation -> String? in
                    guard let first = observation.topCandidates(1).first, first.confidence >= 0.25 else { return nil }
                    let value = ArabicText.latinDigits(first.string).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard (2...12).contains(value.count), value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
                    return value
                }
                if numbers.count == 1 {
                    guesses.append(numbers[0])
                    break
                }
            }
        }
        return guesses
    }

    static func darkInk(_ image:CGImage)->CGImage?{
        let scale=min(3.0,1700/CGFloat(image.width))
        let w=Int(CGFloat(image.width)*scale),h=Int(CGFloat(image.height)*scale)
        guard w>0,h>0,let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),let data=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return nil}
        ctx.interpolationQuality = .high
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        for j in stride(from:0,to:4*w*h,by:4){
            let tone=Int(min(data[j],data[j+1],data[j+2]))
            let v=UInt8(clamping:min((tone-95)*2,255-(Int(data[j+2])-Int(data[j])-10)*9))
            data[j]=v;data[j+1]=v;data[j+2]=v
        }
        return ctx.makeImage()
    }

    private func read(_ image:CGImage,variants:Bool, references:Bool = false)throws->ArchivePageText {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages=Self.languages
        request.usesLanguageCorrection=true
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        var lines=[String](), alternatives=[String]()
        let observations = request.results ?? []
        if observations.count > 1, image.width >= 400 {
            alternatives = try joinedCells(image, observations:observations)
        }
        for observation in observations {
            let candidates=observation.topCandidates(variants ? 3:1)
            guard let best=candidates.first else{continue}
            lines.append(best.string)
            guard variants else{continue}
            // Keep only close Arabic alternatives proposed by Vision on weak scans.
            // Never synthesize a correction or change a digit in a payment reference.
            for candidate in candidates.dropFirst() where candidate.confidence >= best.confidence * 0.8 {
                let a=best.string,b=candidate.string
                guard a.count==b.count else{continue}
                let edits=zip(a,b).filter{$0 != $1}
                guard edits.count==1,let pair=edits.first,
                      [pair.0,pair.1].allSatisfy({$0.isLetter && $0.unicodeScalars.allSatisfy{(0x0600...0x06ff).contains($0.value)}}) else{continue}
                alternatives.append(b)
            }
        }
        if references {
            // A failed optional pass must not discard usable Vision results.
            let guesses = (try? referenceNumbers(image, observations)) ?? []
            try Task.checkCancellation()
            for number in guesses where !lines.contains(where: { ArchivePageIndex.fold($0).contains(number) }) {
                alternatives.append(ArchivePageIndex.possiblePrefix + number)
            }
        }
        return ArchivePageText(text:lines.joined(separator:"\n"),alternatives:alternatives.joined(separator:"\n"))
    }

    // Vision may return two lines for one wrapped Arabic name. Only join
    // observations inside the same physical cell, never across table rows.
    private func joinedCells(_ image:CGImage, observations:[VNRecognizedTextObservation]) throws -> [String] {
        let w = image.width, h = image.height
        guard let gray = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
            let bytes = gray.data else { return [] }
        gray.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        let cells = try withExtendedLifetime(gray) {
            try ArchiveTableCells.find(in:bytes.assumingMemoryBound(to:UInt8.self),width:w,height:h)
        }
        guard !cells.isEmpty else { return [] }
        var groups = [Int:[String]]()
        for observation in observations {
            let box = observation.boundingBox
            let x = Int(box.midX * CGFloat(w)), y = Int((1-box.midY) * CGFloat(h))
            guard let i = cells.firstIndex(where:{ x >= $0.x && x < $0.x+$0.width && y >= $0.y && y < $0.y+$0.height }),
                  let text = observation.topCandidates(1).first?.string,
                  text.contains(where: { $0.isLetter }), !text.contains(where: { $0.isNumber }) else { continue }
            groups[i,default:[]].append(text)
        }
        return groups.keys.sorted().compactMap { i in
            guard let parts = groups[i], parts.count > 1 else { return nil }
            return parts.joined(separator:" ")
        }
    }
}

// Measure a small luminance image. Ink projects onto fewer horizontal rows
// when the baseline is level. Bound the work even for photos and noisy scans.
nonisolated private struct ArchiveScan {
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

    func enhanced(_ image:CGImage)->CGImage? {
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
        return out.makeImage()
    }
}

nonisolated enum ArchivePageReader {
    static func selectedText(url: URL, page index: Int, region: CGRect) throws -> String {
        guard let document = PDFDocument(url:url), let page = document.page(at:index),
              page.pageRef != nil else { throw OfficialBookError.damagedPDF }
        guard document.allowsCopying else { throw CocoaError(.fileReadNoPermission) }
        if let selection = page.selection(for:region), selection.bounds(for:page).intersects(region),
           let native = selection.string?.trimmingCharacters(in:.whitespacesAndNewlines),
           !native.isEmpty { return native }
        return try ArchiveVision().recognizePage(page,region:region).text.trimmingCharacters(in:.whitespacesAndNewlines)
    }

    private static func searchablePDFText(_ text: String) -> String {
        let alternatives = text.components(separatedBy:.newlines).compactMap { line -> String? in
            guard line.unicodeScalars.contains(where:{ (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFC).contains($0.value) }) else { return nil }
            var result = "", latin = ""
            for char in line.precomposedStringWithCompatibilityMapping.reversed() {
                if char.isNumber || (char.isASCII && char.isLetter) { latin.append(char) }
                else { result += String(latin.reversed()); latin = ""; result.append(char) }
            }
            return result + String(latin.reversed())
        }
        return (alternatives + [text]).joined(separator:"\n")
    }

    static func prepare(_ book: OfficialBook, index: ArchivePageIndex, directory: URL = OfficialBookFiles.root, progress: (Int,Int) async -> Void) async throws -> String {
        let bytes = try Data(contentsOf:OfficialBookFiles.file(book.id,in:directory),options:.mappedIfSafe)
        let digest = "v6-vision:" + SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
        if try index.contains(book.id,digest:digest) { return digest }
        guard let document = PDFDocument(data:bytes), document.pageCount==book.pages else { throw OfficialBookError.damagedPDF }
        let engine = ArchiveVision()
        var pages: [String] = []
        for i in 0..<document.pageCount {
            try Task.checkCancellation()
            await progress(i+1,document.pageCount)
            let text = try autoreleasepool {
                guard let page = document.page(at:i), page.pageRef != nil else { throw OfficialBookError.damagedPDF }
                let body = page.string ?? ""
                let native = searchablePDFText(body)
                guard ArchiveVision.needsRecognition(page,embedded:body) else { return native }
                let scan = try engine.recognizePage(page)
                let key = Set(native.split(whereSeparator: \.isNewline).map { ArchivePageIndex.fold(String($0)) })
                let extra = scan.text.split(separator:"\n").filter {
                    !key.contains(ArchivePageIndex.fold(String($0)))
                }
                return ([native] + extra.map(String.init) + [scan.alternatives])
                    .filter { !$0.isEmpty }.joined(separator:"\n")
            }
            pages.append(text)
        }
        try Task.checkCancellation()
        try index.replace(book.id,digest:digest,pages:pages)
        return digest
    }
    #if targetEnvironment(simulator) || os(macOS)
    static func checkFixture(_ url: URL) async throws -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let index = try ArchivePageIndex(directory:folder)
        let book = OfficialBook(id:UUID(),title:"Scan 001",month:"2026",pages:2,createdAt:.now)
        try FileManager.default.copyItem(at:url,to:OfficialBookFiles.file(book.id,in:folder))
        let oldDigest = SHA256.hash(data:try Data(contentsOf:url)).map { String(format:"%02x",$0) }.joined()
        try index.replace(book.id,digest:oldDigest,pages:["", "Archive 002"])
        let digest = try await prepare(book,index:index,directory:folder) { _,_ in }
        for (word,n) in [("المخصصات",1),("٤٨١٦",1),("المصارف",2),("٩٣٧٥",2),("ابي غريب",1),("ابي غريب",2),
                         ("2345678.90",1),("٢٬٣٤٥٬٦٧٨٫٩٠",1),("2.345.678٫90",1)] {
            guard try index.search(word).contains(where:{ $0.book == book.id && $0.digest == digest && $0.page == n }) else {
                print("Archive fixture missing page \(n) for \(word)")
                return false
            }
        }
        guard try index.search("234567890").isEmpty else { return false }
        // بيانات وهمية: تحديد الرقم وحده في صفحة نصية ثم رقم آخر داخل صورة.
        guard let document = PDFDocument(url:url), let page = document.page(at:0),
              let number = document.findString("4816",withOptions:[]).first,
              try selectedText(url:url,page:0,region:number.bounds(for:page)).contains("4816"),
              try selectedText(url:url,page:1,region:CGRect(x:214,y:682,width:65,height:29)) == "9375"
        else { return false }
        return true
    }
    #endif

}
