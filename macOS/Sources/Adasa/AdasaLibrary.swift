import SwiftUI
import Combine

@MainActor final class AdasaLibrary:ObservableObject{
    @Published var scope=AdasaScope()
    @Published var filter=AdasaFilter(){didSet{if oldValue != filter {search()}}}
    @Published var items=[AdasaHit]()
    @Published var selected:String?{didSet{if oldValue != selected {position=0}}}
    @Published var position=0
    @Published var status=AdasaStatus()
    @Published var busy=false
    @Published var paused=false
    @Published var editing=false
    @Published var warning=""
    @Published var storage="—"
    var current:AdasaHit?{items.first{$0.id==selected}}
    var active:Bool{scope.folders.contains{$0.enabled}}
    private let db:URL
    private let config:URL
    private var access=[UUID:URL]()
    private var scanner:Task<Void,Never>?,lookup:Task<Void,Never>?
    private var generation=UUID()
    private var timer:Timer?
    static let shared=AdasaLibrary()
    init(location:URL?=nil){
        let root=location ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Adasa-v1")
        db=root.appendingPathComponent("Index.sqlite")
        config=root.appendingPathComponent("Folders.json")
        do{
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            if FileManager.default.fileExists(atPath:config.path){
                scope=try JSONDecoder().decode(AdasaScope.self,from:Data(contentsOf:config))
                connect()
            }
            _=try AdasaIndex(db)
            if active{scan();search()}
        }catch{warning="تعذّر فتح الفهرس أو المجلدات. "+error.localizedDescription}
        timer=Timer.scheduledTimer(withTimeInterval:300,repeats:true){[weak self] _ in
            Task{@MainActor in if let self,self.active && !self.paused && !self.busy{self.scan()}}
        }
        timer?.tolerance=30
    }
    private func connect(){
        for url in access.values{url.stopAccessingSecurityScopedResource()}
        access.removeAll()
        var updated=scope
        for i in scope.folders.indices where scope.folders[i].enabled{
            let folder=scope.folders[i]
            do{
                var stale=false
                let u=try URL(resolvingBookmarkData:folder.bookmark,options:[.withSecurityScope,.withoutUI],relativeTo:nil,bookmarkDataIsStale:&stale)
                guard u.startAccessingSecurityScopedResource() else{throw AdasaArchiveFailure("تعذّر الوصول")}
                access[folder.id]=u
                updated.folders[i].path=adasaCanonical(u)
                if stale{updated.folders[i].bookmark=try AdasaSource(u).bookmark}
            }catch{warning="أعد اختيار المجلد من Finder للسماح بالقراءة — "+folder.name}
        }
        if scope != updated{
            scope=updated
            try? JSONEncoder().encode(updated).write(to:config,options:.atomic)
        }
    }
    func apply(_ draft:AdasaScope){
        do{try JSONEncoder().encode(draft).write(to:config,options:.atomic)}
        catch{warning="تعذّر حفظ المجلدات";return}
        scanner?.cancel()
        lookup?.cancel()
        warning="";items=[];selected=nil
        scope=draft
        connect()
        filter.folder=""
        editing=false
        scan();search()
    }
    func scan(){
        let previous=scanner
        previous?.cancel()
        busy=true;paused=false;status=AdasaStatus()
        let token=UUID(),scope=scope,db=db,available=Set(access.keys)
        generation=token
        scanner=Task.detached(priority:.utility){[weak self] in
            do{
                await previous?.value
                try Task.checkCancellation()
                let index=try AdasaIndex(db)
                var last=Date.distantPast,lastSearch=Date()
                let finished=try index.refresh(scope,available:available){s in
                    if Date().timeIntervalSince(last)<0.25{return}
                    last=Date()
                    let refresh=last.timeIntervalSince(lastSearch)>3
                    if refresh{lastSearch=last}
                    Task{@MainActor [weak self] in
                        guard let self,self.generation==token,self.busy else{return}
                        self.status=s
                        if refresh{self.search()}
                    }
                }
                try Task.checkCancellation()
                await self?.finish(token,finished)
            }catch{
                if !Task.isCancelled{await self?.fail(token,error.localizedDescription)}
            }
        }
    }
    private func finish(_ token:UUID,_ result:AdasaStatus){
        guard generation==token else{return}
        busy=false;status=result;search()
        let bytes=["","-wal","-shm"].reduce(Int64(0)){$0+((try? FileManager.default.attributesOfItem(atPath:db.path+$1)[.size] as? NSNumber)?.int64Value ?? 0)}
        storage=ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)
    }
    private func fail(_ token:UUID,_ error:String){
        guard generation==token else{return}
        busy=false;warning=error
    }
    func pause(){
        generation=UUID();scanner?.cancel();busy=false;paused=true;search()
    }
    func search(){
        lookup?.cancel()
        let db=db,scope=scope,f=filter
        lookup=Task.detached(priority:.userInitiated){[weak self] in
            do{
                try await Task.sleep(for:.milliseconds(130))
                let results=try AdasaIndex(db).search(f,scope)
                try Task.checkCancellation()
                await self?.accept(results,f)
            }catch{if !Task.isCancelled{await self?.report(error.localizedDescription)}}
        }
    }
    func report(_ message:String){warning=message}
    private func accept(_ results:[AdasaHit],_ f:AdasaFilter){
        guard filter==f,!Task.isCancelled else{return}
        let old=current
        items=results
        if current==nil{selected=items.first?.id}
        if old != current{position=0}
    }
    func step(_ delta:Int){
        guard !items.isEmpty else{return}
        let i=items.firstIndex{$0.id==selected} ?? 0
        selected=items[max(0,min(items.count-1,i+delta))].id
    }
    func reveal(_ hit:AdasaHit){
        guard AdasaFileInfo(hit.url)?.directory == false else {
            warning="تعذّر العثور على الملف. حدّث الفهرس وتأكد من اتصال المجلد."
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([hit.url])
    }
    func open(_ hit:AdasaHit){
        guard let file=AdasaFileInfo(hit.url),!file.directory,!scope.localOnly || !file.cloud else{
            warning="الملف غير متاح محلياً. نزّله من Finder أولاً.";return
        }
        if !NSWorkspace.shared.open(hit.url){warning="تعذّر فتح الملف الأصلي"}
    }
}
