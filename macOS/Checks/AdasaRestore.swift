import AppKit
import PDFKit
@testable import MahasibiMac

@main enum AdasaRestore {
    static func main() throws {
        let root=FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let lens=root.appendingPathComponent("Adasa-v1")
        let folder=root.appendingPathComponent("OneDrive")
        for dir in [lens,folder] {try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)}
        let store=PayrollStore(root:root.appendingPathComponent("Mahasibi/Library-v1"))
        let input=CommandLine.arguments.dropFirst().map{URL(fileURLWithPath:$0)}
        let old=try store.install(input[0],name:"test",expected:nil).history.current!
        let url=folder.appendingPathComponent("sample.pdf")
        var box=CGRect(x:0,y:0,width:480,height:350)
        let ctx=CGContext(url as CFURL,mediaBox:&box,nil)!
        ctx.beginPDFPage(nil)
        ctx.textPosition=CGPoint(x:30,y:150)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:"المدائن ١٢٣",attributes:[.font:NSFont.systemFont(ofSize:26)])),ctx)
        ctx.endPDFPage();ctx.closePDF()
        if input.count>3 {try Data(contentsOf:url).write(to:input[3])}
        let scope=AdasaScope(folders:[try AdasaSource(folder)])
        let db=lens.appendingPathComponent("Index.sqlite")
        let config=lens.appendingPathComponent("Folders.json")
        try JSONEncoder().encode(scope).write(to:config)
        let index=try AdasaIndex(db)
        let status=try index.refresh(scope,available:Set(scope.folders.map(\.id))){_ in}
        precondition(status.indexed==1 && status.errors==0)
        func verify() throws {
            let copy=try JSONDecoder().decode(AdasaScope.self,from:Data(contentsOf:config))
            let found=try AdasaIndex(db).search(AdasaFilter(text:"المدائن"),copy)
            precondition(found.count==1 && !found[0].hits.isEmpty)
        }
        try verify()
        func hashes()throws->[String]{
            try [config,db,lens.appendingPathComponent("Index.sqlite-wal")].map{try PayrollStore.digest($0)}
        }
        let before=try hashes()
        let incoming=try PayrollStore.Incoming(file:input[1],name:"test2",digest:PayrollStore.digest(input[1]))
        let next=try store.accept(incoming,expected:old.id).history.current!
        precondition(next.id != old.id)
        let after=try hashes()
        precondition(before==after)
        try verify()
        do {
            _=try store.install(input[2],name:"damaged",expected:next.id)
            fatalError("bad backup accepted")
        }catch{}
        let exported=root.appendingPathComponent("export.zip")
        try store.export(next,to:exported)
        let digest=try PayrollStore.digest(exported)
        let final=try hashes()
        precondition(digest==next.digest && final==before)
        try verify()
        let refreshed=try index.refresh(scope,available:Set(scope.folders.map(\.id))){_ in}
        precondition(refreshed.total==0 && refreshed.indexed==1)
        let unavailable=try index.refresh(scope,available:[]){_ in}
        precondition(unavailable.errors>0 && unavailable.indexed==1)
        try verify()
        try Data("broken".utf8).write(to:url,options:.atomic)
        let failed=try index.refresh(scope,available:Set(scope.folders.map(\.id))){_ in}
        precondition(failed.errors>0 && failed.indexed==1)
        try verify()
        print("PASS Mac restore, failed import, export and Adasa settings, index, WAL, search")
    }
}
