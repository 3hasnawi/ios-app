import Foundation
import PDFKit
import CryptoKit
import Vision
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

struct ArchiveText:Sendable {
    let text:String,key:String
    init(_ text:String){self.text=text;key=Self.fold(text)}
    static func fold(_ value:String)->String {
        let normalized=ArabicText.normalize(ArabicText.latinDigits(value.precomposedStringWithCompatibilityMapping))
        return String(normalized.filter{$0.isLetter || $0.isNumber})
    }
    static func terms(_ query:String)->[String] {
        query.split(whereSeparator:\.isWhitespace).map{fold(String($0))}.filter{!$0.isEmpty}
    }
    func excerpt(_ terms:[String])->String? {
        text.components(separatedBy:.newlines).first { line in
            let key=Self.fold(line)
            return terms.contains{key.contains($0)}
        }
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
        let digest:Data,languages:[String],pages:[String],revision:UUID?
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
    func cached(_ book:ArchivedDocument,_ data:@autoclosure () throws ->Data)rethrows->[String]? {
        let url=directory.appendingPathComponent(book.id.uuidString+".json")
        guard let bytes=try? Data(contentsOf:url),let entry=try? JSONDecoder().decode(Cache.self,from:bytes),
              entry.languages==languages,entry.pages.count==book.pages else{return nil}
        if revision != nil && revision==entry.revision{return entry.pages}
        guard entry.digest==Data(SHA256.hash(data:try data())) else{return nil}
        if revision != nil{save(book,entry.digest,entry.pages)}
        return entry.pages
    }
    private func save(_ book:ArchivedDocument,_ digest:Data,_ pages:[String]){
        let entry=Cache(digest:digest,languages:languages,pages:pages,revision:revision)
        try? JSONEncoder().encode(entry).write(to:directory.appendingPathComponent(book.id.uuidString+".json"),options:.atomic)
    }
    func extract(_ book:ArchivedDocument,_ data:Data,progress:(Int,String) async ->Void)async throws->Int {
        guard let pdf=PDFDocument(data:data),pdf.pageCount==book.pages else{throw BackupError.notBackup}
        var pages=[String](), failures=0
        for i in 0..<book.pages {
            try Task.checkCancellation()
            let text:String=autoreleasepool {
                guard let page=pdf.page(at:i) else{failures+=1;return ""}
                let embedded=page.string ?? ""
                guard Self.needsRecognition(page,embedded:embedded) else{return embedded}
                do{
                    let recognized=try recognize(page)
                    if embedded.isEmpty{return recognized}
                    let key=ArchiveText.fold(embedded)
                    let extra=recognized.split(separator:"\n").filter{!key.contains(ArchiveText.fold(String($0)))}
                    return ([embedded]+extra.map(String.init)).joined(separator:"\n")
                }
                catch{failures+=1;return embedded}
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
    func recognize(_ page:PDFPage)throws->String {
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
        ctx.concatenate(ref.getDrawingTransform(.cropBox,rect:rect,rotate:0,preserveAspectRatio:true))
        ctx.drawPDFPage(ref)
        guard let image=ctx.makeImage() else{throw BackupError.notBackup}
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages=languages
        request.usesLanguageCorrection=true
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        return request.results?.compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n") ?? ""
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
            var matches=[Int]()
            for (index,page) in content {
                if Task.isCancelled{return []}
                if required.allSatisfy({page.key.contains($0)}) {matches.append(index)}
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
