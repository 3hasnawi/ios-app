import Foundation
import SQLite3

struct AdasaSource:Codable,Identifiable,Equatable {
    var id=UUID()
    var path:String
    var bookmark:Data
    var enabled=true
    var name:String{URL(fileURLWithPath:path).lastPathComponent}
    init(_ url:URL)throws{
        path=adasaCanonical(url)
        bookmark=try url.bookmarkData(options:[.withSecurityScope,.securityScopeAllowOnlyReadAccess],includingResourceValuesForKeys:nil,relativeTo:nil)
    }
}
struct AdasaScope:Codable,Equatable{
    var folders=[AdasaSource]()
    var recursive=true,localOnly=true
    func contains(_ path:String)->Bool{
        folders.contains{f in
            guard f.enabled,path.hasPrefix(f.path+"/") else{return false}
            return recursive || URL(fileURLWithPath:path).deletingLastPathComponent().path==f.path
        }
    }
}
struct AdasaFilter:Equatable{
    var text="",folder="",kind="",days=0
}
struct AdasaMatch:Equatable{let page:Int,rects:[CGRect];var possible=false}
struct AdasaHit:Identifiable,Equatable{
    let url:URL
    var id:String{url.path}
    let stamp:String
    var snippet:String
    var hits=[AdasaMatch]()
    var name:String{url.deletingPathExtension().lastPathComponent}
}
struct AdasaStatus{
    var done=0,total=0,changed=0,cloud=0,errors=0,indexed=0
    var usingCPU=false
    var detail="جارٍ حصر الملفات…"
    var issue=""
}
struct AdasaFileInfo {
    // Older OCR results remain viewable while the same file awaits a rescan.
    func matchesContent(_ indexed:String)->Bool{
        if stamp==indexed{return true}
        guard indexed.hasPrefix("ink1-") || indexed.hasPrefix("ink2-") || indexed.hasPrefix("ink3-") else{return false}
        return indexed.dropFirst(5)==stamp.dropFirst(5)
    }
    let stamp:String,date:Double,cloud:Bool,directory:Bool
    init?(_ url:URL){
        var s=stat()
        guard lstat(url.path,&s)==0 else{return nil}
        let mode=s.st_mode&S_IFMT
        guard mode==S_IFREG || mode==S_IFDIR else{return nil}
        directory=mode==S_IFDIR
        date=Double(s.st_mtimespec.tv_sec)
        stamp="ink4-\(s.st_ino)-\(s.st_size)-\(s.st_mtimespec.tv_sec)-\(s.st_mtimespec.tv_nsec)"
        cloud=(s.st_flags & UInt32(SF_DATALESS)) != 0
    }
}
final class AdasaIndex {
    static let types:Set<String>=["pdf","png","jpg","jpeg","heic","heif","tif","tiff","webp","bmp"]
    let db:OpaquePointer
    init(_ url:URL)throws{
        var handle:OpaquePointer?
        guard sqlite3_open(url.path,&handle)==SQLITE_OK,let handle else{sqlite3_close(handle);throw AdasaArchiveFailure("تعذّر فتح الفهرس المحلي")}
        db=handle
        sqlite3_busy_timeout(db,5000)
        try exec("PRAGMA foreign_keys=ON")
        try exec("PRAGMA journal_mode=WAL")
        try exec("CREATE TABLE IF NOT EXISTS doc(path TEXT PRIMARY KEY,stamp TEXT,date REAL,name TEXT)")
        try exec("CREATE TABLE IF NOT EXISTS page(path TEXT REFERENCES doc(path) ON DELETE CASCADE,num INTEGER,content TEXT,lines BLOB,PRIMARY KEY(path,num))")
    }
    deinit{sqlite3_close(db)}
    var error:AdasaArchiveFailure{AdasaArchiveFailure(String(cString:sqlite3_errmsg(db)))}
    private func exec(_ sql:String,_ args:[Any]=[],row:((OpaquePointer)throws->Void)?=nil)throws{
        var q:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&q,nil)==SQLITE_OK,let q else{throw error}
        defer{sqlite3_finalize(q)}
        let copy=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        for (j,arg) in args.enumerated(){
            let i=Int32(j+1)
            let rc:Int32
            switch arg{
            case let d as Data:rc=d.withUnsafeBytes{sqlite3_bind_blob(q,i,$0.baseAddress,Int32($0.count),copy)}
            case let n as Int:rc=sqlite3_bind_int64(q,i,Int64(n))
            case let n as Double:rc=sqlite3_bind_double(q,i,n)
            default:rc=sqlite3_bind_text(q,i,String(describing:arg),-1,copy)
            }
            guard rc==SQLITE_OK else{throw error}
        }
        while true{
            let r=sqlite3_step(q)
            if r==SQLITE_DONE{return}
            guard r==SQLITE_ROW else{throw error}
            try row?(q)
        }
    }
    func string(_ q:OpaquePointer,_ i:Int32)->String{String(cString:sqlite3_column_text(q,i))}
    func update(_ url:URL,_ info:AdasaFileInfo,_ reader:AdasaReader)throws{
        try exec("BEGIN IMMEDIATE")
        do{
            try exec("DELETE FROM doc WHERE path=?",[url.path])
            try exec("INSERT INTO doc VALUES(?,?,?,?)",[url.path,info.stamp,info.date,AdasaArchiveText.fold(url.lastPathComponent)])
            try reader.pages(url){n,lines in
                let contents=lines.map(\.key).joined(separator:"\n")
                try exec("INSERT INTO page VALUES(?,?,?,?)",[url.path,n,contents,try (JSONEncoder().encode(lines) as NSData).compressed(using:.lzfse) as Data])
            }
            try Task.checkCancellation()
            guard let now=AdasaFileInfo(url),now.stamp==info.stamp else{throw AdasaArchiveFailure("تغيّر الملف أثناء القراءة")}
            try exec("COMMIT")
        }catch{try? exec("ROLLBACK");throw error}
    }
    func refresh(_ scope:AdasaScope,available:Set<UUID>,progress:(AdasaStatus)->Void)throws->AdasaStatus{
        var status=AdasaStatus(),old=[String:String](),seen=Set<String>(),files=[(URL,AdasaFileInfo)]()
        var complete=true
        try exec("SELECT path,stamp FROM doc"){q in old[self.string(q,0)]=self.string(q,1)}
        let fm=FileManager.default
        for folder in scope.folders where folder.enabled{
            let root=URL(fileURLWithPath:folder.path)
            guard available.contains(folder.id),let dir=AdasaFileInfo(root),dir.directory else{
                complete=false;status.errors+=1;status.issue="أعد ربط مجلد "+folder.name;continue
            }
            var options:FileManager.DirectoryEnumerationOptions=[.skipsHiddenFiles,.skipsPackageDescendants]
            if !scope.recursive{options.insert(.skipsSubdirectoryDescendants)}
            guard let walk=fm.enumerator(at:root,includingPropertiesForKeys:[],options:options,errorHandler:{_,_ in complete=false;return true}) else{complete=false;continue}
            for case let url as URL in walk{
                try Task.checkCancellation()
                guard let info=AdasaFileInfo(url) else{continue}
                if scope.localOnly && info.cloud && info.directory{walk.skipDescendants();complete=false;status.cloud+=1;continue}
                guard !info.directory,Self.types.contains(url.pathExtension.lowercased()),seen.insert(url.path).inserted else{continue}
                if scope.localOnly && info.cloud{status.cloud+=1;continue}
                if info.cloud, let stamp = old[url.path], info.matchesContent(stamp) { continue }
                if old[url.path] != info.stamp{files.append((url,info))}
            }
        }
        try Task.checkCancellation()
        if !complete && status.issue.isEmpty{status.issue="تعذّرت قراءة بعض المجلدات. تأكد من توفرها على الماك."}
        try exec("BEGIN IMMEDIATE")
        do{
            for path in old.keys where !scope.contains(path) || (complete && !seen.contains(path)){
                try exec("DELETE FROM doc WHERE path=?",[path])
            }
            try exec("COMMIT")
        }catch{try? exec("ROLLBACK");throw error}
        // Read local pages first, then hydrate one cloud file at a time.
        let pending=files.filter{old[$0.0.path]==nil}
        files = pending.filter{!$0.1.cloud} + pending.filter{$0.1.cloud} + files.filter{old[$0.0.path] != nil}
        status.total=files.count
        try exec("SELECT count(*) FROM doc"){status.indexed=Int(sqlite3_column_int64($0,0))}
        guard !files.isEmpty else{status.detail="اكتملت الفهرسة";return status}
        let reader=AdasaReader()
        var failures=0
        for (url,info) in files{
            try Task.checkCancellation()
            do{
                guard var current=AdasaFileInfo(url),!current.directory else{throw AdasaArchiveFailure("ملف غير متاح")}
                if scope.localOnly && current.cloud{status.cloud+=1;status.done+=1;continue}
                if current.cloud, let stamp = old[url.path], current.matchesContent(stamp) { status.done+=1;continue }
                if current.cloud {
                    status.detail="تنزيل · "+url.lastPathComponent
                    progress(status)
                    let file=try FileHandle(forReadingFrom:url)
                    defer{try? file.close()}
                    _=try file.read(upToCount:1)
                    try Task.checkCancellation()
                    guard let hydrated=AdasaFileInfo(url) else{throw AdasaArchiveFailure("تعذّر التنزيل")}
                    current=hydrated
                }
                status.detail="قراءة · "+url.lastPathComponent
                progress(status)
                try autoreleasepool{try update(url,current,reader)}
                failures=0
                status.usingCPU=reader.usingCPU
                status.changed+=1
                if old[url.path]==nil{status.indexed+=1}
            }catch{
                try Task.checkCancellation()
                status.errors+=1
                if error is AdasaRecognitionFailure {
                    failures+=1
                    status.issue=error.localizedDescription
                    if failures>=3 {return status}
                }else{
                    failures=0
                    status.issue=(info.cloud ? "تعذّر تنزيل أو قراءة ":"تعذّرت قراءة ")+url.lastPathComponent
                }
            }
            status.done+=1
        }
        status.detail="اكتملت الفهرسة"
        return status
    }
    func search(_ f:AdasaFilter,_ scope:AdasaScope)throws->[AdasaHit]{
        let terms=AdasaArchiveText.terms(f.text),query=AdasaArchiveText.Query(terms)
        if !f.text.isEmpty && terms.isEmpty{return []}
        var hits=[AdasaHit]()
        let cutoff=f.days==0 ? 0:Date().addingTimeInterval(-86400*Double(f.days)).timeIntervalSince1970
        var candidates=Set<String>()
        if let longest=terms.max(by:{$0.count<$1.count}){
            try exec("SELECT DISTINCT path FROM page WHERE instr(content,?)>0",[longest]){p in
                try Task.checkCancellation()
                candidates.insert(self.string(p,0))
            }
        }
        try exec("SELECT path,stamp,name FROM doc WHERE date>=? ORDER BY date DESC,path",[cutoff]){q in
            try Task.checkCancellation()
            let path=self.string(q,0),url=URL(fileURLWithPath:path)
            guard scope.contains(path),f.folder.isEmpty || path.hasPrefix(f.folder+"/"),
                  f.kind.isEmpty || (f.kind=="PDF")==(url.pathExtension.lowercased()=="pdf") else{return}
            let named=query.matches(Data(self.string(q,2).utf8))
            guard named || candidates.contains(path) else{return}
            var item=AdasaHit(url:url,stamp:self.string(q,1),snippet:url.deletingLastPathComponent().lastPathComponent)
            if candidates.contains(path),let longest=terms.max(by:{$0.count<$1.count}){
                try self.exec("SELECT num,content,lines FROM page WHERE path=? AND instr(content,?)>0 ORDER BY num",[path,longest]){p in
                    try Task.checkCancellation()
                    let content=self.string(p,1)
                    guard query.matches(Data(content.utf8)),let bytes=sqlite3_column_blob(p,2) else{return}
                    let lines=try JSONDecoder().decode([AdasaLine].self,from:NSData(bytes:bytes,length:Int(sqlite3_column_bytes(p,2))).decompressed(using:.lzfse) as Data)
                    let page=Int(sqlite3_column_int(p,0))
                    var found=[AdasaMatch]()
                    for line in lines where query.matches(Data(line.key.utf8)){
                        if item.hits.isEmpty && found.isEmpty{item.snippet=line.text}
                        let boxes=line.ranges(terms)
                        if terms.count==1 && !boxes.isEmpty{found += boxes.map{AdasaMatch(page:page,rects:[$0],possible:line.possible==true)}}
                        else{found.append(AdasaMatch(page:page,rects:boxes,possible:line.possible==true))}
                    }
                    if found.isEmpty{
                        let matched=lines.filter{!$0.ranges(terms).isEmpty}
                        if item.hits.isEmpty{item.snippet=matched.first?.text ?? item.snippet}
                        found=[AdasaMatch(page:page,rects:matched.flatMap{$0.ranges(terms)},possible:matched.contains{$0.possible==true})]
                    }
                    item.hits += found
                }
            }
            if named || !item.hits.isEmpty{hits.append(item)}
        }
        return hits
    }
}

func adasaCanonical(_ url:URL)->String{
    guard let ptr=realpath(url.path,nil) else{return url.standardizedFileURL.path}
    defer{free(ptr)}
    return String(cString:ptr)
}
