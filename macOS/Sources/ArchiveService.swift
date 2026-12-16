import Foundation
import PDFKit
import CryptoKit
import Vision
import Accelerate
import ZIPFoundation

struct ArchiveFailure:LocalizedError {
    let message:String
    init(_ text:String){message=text}
    var errorDescription:String?{message}
}

struct ArchivedDocument:Identifiable,Decodable,Sendable {
    let id:UUID,title:String,month:String,pages:Int,entity:String?,number:String?
    var path:String{"books/"+id.uuidString+".pdf"}
    var fields:String{[title,month,entity ?? "",number ?? ""].joined(separator:" ")}
}

struct ArchiveWrite:Sendable {
    let revision:LocalRevision, action:String, id:UUID, title:String, month:String, entity:String, number:String, data:Data?
    func run(store:PayrollStore = .standard)throws -> LocalSession {
        let copy=try ScratchSpace(.ledger, revision: revision.id)
        defer{withExtendedLifetime(copy){}}
        let root=copy.root
        try store.bookCopy(revision,to:root.appendingPathComponent("base.zip"))
        try data?.write(to:root.appendingPathComponent("input.pdf"))
        try JSONEncoder().encode(["operation":"archiveBook","bookDigest":revision.bookDigest ?? "","action":action,"id":id.uuidString,"title":title,"month":month,"entity":entity,"number":number]).write(to:root.appendingPathComponent("request.json"))
        return try store.editBook(copy.url,name:"الأرشيف · "+title,revision:revision,page:.archive){
            _=try MonthEngine.execute(root)
        }
    }
}

struct ArchivePageText:Codable,Sendable {
    var text:String
    var alternatives:String = ""
}

struct ArchiveText:Sendable {
    let text:String
    private let alternatives:String
    private let key:Data

    init(_ text:String){ self.init(ArchivePageText(text:text)) }
    init(_ page:ArchivePageText) {
        text=page.text
        alternatives=page.alternatives
        let source=page.alternatives.isEmpty ? page.text : page.text+"\n"+page.alternatives
        // A separator prevents a word or a number from spanning different rows.
        key=Data(source.split(whereSeparator:\.isNewline).map{Self.fold(String($0))}.joined(separator:"\n").utf8)
    }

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
    func matches(_ query:Query)->Bool {query.matches(key)}
    static func fold(_ value:String)->String {
        let normalized=ArabicText.normalize(ArabicText.latinDigits(value.precomposedStringWithCompatibilityMapping))
        return String(normalized.filter{$0.isLetter || $0.isNumber})
    }
    static func terms(_ query:String)->[String] {
        query.split(whereSeparator:\.isWhitespace).map{fold(String($0))}.filter{!$0.isEmpty}
    }
    func excerpt(_ terms:[String])->String? {
        let query=Query(terms)
        var first:String?
        for source in [text,alternatives] {
            for line in source.split(whereSeparator:\.isNewline) {
                let folded=Data(Self.fold(String(line)).utf8)
                if query.matches(folded) {return String(line)}
                if first==nil && query.terms.contains(where:{folded.range(of:$0) != nil}) {first=String(line)}
            }
        }
        return first
    }
}

struct ArchiveIndex {
    let zip:Archive, index:CheckedArchive.Index, books:[ArchivedDocument]
    init(_ url:URL)throws {
        let zip=try Archive(url:url,accessMode:.read)
        self.zip=zip
        index=try CheckedArchive.Index(zip,backupURL:url)
        if let item=index["books/index.json"] {
            books=try JSONDecoder().decode([ArchivedDocument].self,from:CheckedArchive.data(item,from:zip,limit:index.ledgerIndexLimit))
        }else{books=[]}
    }
    func read(_ book:ArchivedDocument)throws->Data {
        guard let item=index[book.path] else{throw BackupError.notBackup}
        return try CheckedArchive.data(item,from:zip,limit:60_000_000)
    }
}

struct ArchiveOCR {
    struct Cache:Codable {
        let digest:Data,languages:[String],pages:[ArchivePageText],revision:UUID?
        var format:Int?=nil
    }
    let directory:URL,languages:[String],revision:UUID?
    init(revision:UUID?=nil,directory:URL=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("Mahasibi/ArchiveOCR-v1")){
        self.directory=directory
        self.revision=revision
        let supported=(try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        languages=[supported.first{$0.hasPrefix("ar-")},"en-US"].compactMap{$0}
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    }
    func prune(_ books:[ArchivedDocument]){
        let keep=Set(books.map{$0.id.uuidString+".json"})
        for name in (try? FileManager.default.contentsOfDirectory(atPath:directory.path)) ?? [] where name.hasSuffix(".json") && !keep.contains(name){
            try? FileManager.default.removeItem(at:directory.appendingPathComponent(name))
        }
    }
    // Installed revisions are immutable. After a write, reuse OCR only for a byte-identical PDF.
    func cached(_ book:ArchivedDocument,_ data:@autoclosure () throws ->Data)rethrows->[ArchivePageText]? {
        let url=directory.appendingPathComponent(book.id.uuidString+".json")
        guard let bytes=try? Data(contentsOf:url),let entry=try? JSONDecoder().decode(Cache.self,from:bytes),
              entry.format==2,entry.languages==languages,entry.pages.count==book.pages else{return nil}
        if revision != nil && revision==entry.revision{return entry.pages}
        guard entry.digest==Data(SHA256.hash(data:try data())) else{return nil}
        if revision != nil{save(book,entry.digest,entry.pages)}
        return entry.pages
    }
    private func save(_ book:ArchivedDocument,_ digest:Data,_ pages:[ArchivePageText]){
        let entry=Cache(digest:digest,languages:languages,pages:pages,revision:revision,format:2)
        try? JSONEncoder().encode(entry).write(to:directory.appendingPathComponent(book.id.uuidString+".json"),options:.atomic)
    }
    func extract(_ book:ArchivedDocument,_ data:Data,progress:(Int,ArchivePageText) async ->Void)async throws->Int {
        guard let pdf=PDFDocument(data:data),pdf.pageCount==book.pages else{throw BackupError.notBackup}
        var pages=[ArchivePageText](), failures=0
        for i in 0..<book.pages {
            try Task.checkCancellation()
            let text:ArchivePageText=autoreleasepool {
                guard let page=pdf.page(at:i) else{failures+=1;return ArchivePageText(text:"")}
                let embedded=page.string ?? ""
                var result=ArchivePageText(text:embedded)
                // Some PDF producers store Arabic presentation forms in visual order.
                result.alternatives=embedded.split(whereSeparator:\.isNewline).compactMap { line -> String? in
                    guard line.unicodeScalars.contains(where:{(0xfb50...0xfdff).contains($0.value) || (0xfe70...0xfefc).contains($0.value)}) else{return nil}
                    return String(line.precomposedStringWithCompatibilityMapping.reversed().map{$0.isLetter ? $0:" "})
                }.joined(separator:"\n")
                guard Self.needsRecognition(page,embedded:embedded) else{return result}
                do {
                    let recognized=try recognizePage(page)
                    if embedded.isEmpty {return recognized}
                    let key=ArchiveText.fold(embedded)
                    let extra=recognized.text.split(separator:"\n").filter{!key.contains(ArchiveText.fold(String($0)))}
                    result.text=([embedded]+extra.map(String.init)).joined(separator:"\n")
                    if !recognized.alternatives.isEmpty {result.alternatives+="\n"+recognized.alternatives}
                } catch {failures+=1}
                return result
            }
            pages.append(text)
            await progress(i,text)
        }
        try Task.checkCancellation()
        if failures==0 {
            save(book,Data(SHA256.hash(data:data)),pages)
        }
        return failures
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
    func recognize(_ page:PDFPage)throws->String {try recognizePage(page).text}
    private func recognizePage(_ page:PDFPage)throws->ArchivePageText {
        guard let ref=page.pageRef else{throw BackupError.notBackup}
        let size=ref.getBoxRect(.cropBox).size
        let rotated=ref.rotationAngle % 180 != 0
        let scale=2400/max(size.width,size.height)
        guard scale.isFinite,scale>0 else{throw BackupError.notBackup}
        let w=Int((rotated ? size.height:size.width)*scale),h=Int((rotated ? size.width:size.height)*scale)
        guard w>0,h>0,let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{throw BackupError.notBackup}
        let rect=CGRect(x:0,y:0,width:w,height:h)
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(rect)
        // CGPDFPage may centre at 1:1 instead of enlarging a small crop box.
        // Apply the pixel scale explicitly and leave rotation and offsets to Quartz.
        let native=CGRect(x:0,y:0,width:rotated ? size.height:size.width,height:rotated ? size.width:size.height)
        ctx.scaleBy(x:rect.width/native.width,y:rect.height/native.height)
        ctx.concatenate(ref.getDrawingTransform(.cropBox,rect:native,rotate:0,preserveAspectRatio:true))
        ctx.drawPDFPage(ref)
        guard let image=ctx.makeImage() else{throw BackupError.notBackup}
        try Task.checkCancellation()
        let scan=ArchiveScan(image)
        let first=try autoreleasepool {try read(image,variants:scan?.weak==true)}
        guard let scan,scan.weak || (first.text.isEmpty && scan.ink>0.0001) else{return first}
        try Task.checkCancellation()
        guard let enhanced=scan.enhanced(image),let retry=try? read(enhanced,variants:true) else{return first}
        if first.text.isEmpty {return retry}
        var known=Set(first.text.split(separator:"\n").map{ ArchiveText.fold(String($0)) })
        var alternatives=[String]()
        for source in [retry.text,first.alternatives,retry.alternatives] {
            for line in source.split(separator:"\n") where known.insert(ArchiveText.fold(String(line))).inserted {
                alternatives.append(String(line))
            }
        }
        return ArchivePageText(text:first.text,alternatives:alternatives.joined(separator:"\n"))
    }

    private func read(_ image:CGImage,variants:Bool)throws->ArchivePageText {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages=languages
        request.usesLanguageCorrection=true
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        var lines=[String](), alternatives=[String]()
        for observation in request.results ?? [] {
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
        return ArchivePageText(text:lines.joined(separator:"\n"),alternatives:alternatives.joined(separator:"\n"))
    }
}

// Measure a small luminance image. Ink projects onto fewer horizontal rows
// when the baseline is level. Bound the work even for photos and noisy scans.
struct ArchiveScan {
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

struct ArchiveHit:Identifiable,Sendable {
    let book:ArchivedDocument, matches:[Int],snippet:String?
    var id:UUID{book.id}
    static func search(_ books:[ArchivedDocument],_ pages:[UUID:[Int:ArchiveText]],_ query:String,_ month:String,_ entity:String)->[Self] {
        let terms=ArchiveText.terms(query)
        var hits=[Self]()
        for book in books {
            if Task.isCancelled{return []}
            guard (month.isEmpty || month==book.month),(entity.isEmpty || entity==book.entity) else{continue}
            if terms.isEmpty{hits.append(Self(book:book,matches:[],snippet:nil));continue}
            let metadata=ArchiveText.fold(book.fields)
            let needed=terms.filter{!metadata.contains($0)}
            let content=pages[book.id] ?? [:]
            let required=needed.isEmpty ? terms:needed
            let lookup=ArchiveText.Query(required)
            var matches=[Int]()
            for (index,page) in content {
                if Task.isCancelled{return []}
                if page.matches(lookup) {matches.append(index)}
            }
            guard needed.isEmpty || !matches.isEmpty else{continue}
            matches.sort()
            hits.append(Self(book:book,matches:matches,snippet:matches.first.flatMap{content[$0]?.excerpt(terms)}))
        }
        return hits
    }
}

struct ArchiveResult:Identifiable,Sendable {
    struct ID:Hashable,Sendable{
        let book:UUID
        let page:Int?
    }
    let hit:ArchiveHit
    let page:Int?
    let snippet:String?
    var id:ID{ID(book:hit.id,page:page)}
    static func search(_ books:[ArchivedDocument],_ pages:[UUID:[Int:ArchiveText]],_ query:String,_ month:String,_ entity:String)->[Self]{
        let terms=ArchiveText.terms(query)
        var results=[Self]()
        for hit in ArchiveHit.search(books,pages,query,month,entity){
            if hit.matches.isEmpty{results.append(Self(hit:hit,page:nil,snippet:nil))}
            for page in hit.matches{
                if Task.isCancelled{return []}
                let snippet=page==hit.matches.first ? hit.snippet:pages[hit.id]?[page]?.excerpt(terms)
                results.append(Self(hit:hit,page:page,snippet:snippet))
            }
        }
        return results
    }
}

extension ArchiveIndex {
    func months()throws->Set<String>{
        struct Header:Decodable{let months:[String]}
        guard let item=index["manifest.json"] else{throw BackupError.notBackup}
        return try Set(JSONDecoder().decode(Header.self,from:CheckedArchive.data(item,from:zip,limit:8<<20)).months)
    }
}
