import Foundation

struct FinanceCommand:Decodable,Sendable {
    let title,op,id,key,mode:String
    init(_ op:String,id:String="",key:String=""){
        self.op=op;self.id=id;self.key=key;mode=["mergeAgency","mergeReference","foodSave"].contains(op) ? "write":"";title=""
    }
}
struct FinancePage:Decodable,Sendable {
    struct Field:Decodable,Sendable {let key,title,value:String;let options:[String]?}
    struct Row:Decodable,Sendable {let title,detail,value:String;let commands:[FinanceCommand];var amounts:[String]?=nil}
    let title,info,file,marker:String
    var letterKind:String?=nil
    var letterId:UUID?=nil
    let landscape,changed:Bool
    let warnings:[String],actions:[FinanceCommand],fields:[Field],rows:[Row]
}
struct FinanceInput:Sendable {
    let temporary:TemporaryBackup
    let names:[String]
    let filename:String
    var root:URL {temporary.url.deletingLastPathComponent()}
    init(_ urls:[URL],csv:Bool)throws {
        guard let first=urls.first,!urls.isEmpty,urls.count<=128 else{throw StoreProblem("راجع عدد الملفات المحددة.")}
        temporary=try TemporaryBackup()
        filename=first.lastPathComponent
        names=csv ? urls.indices.map{String($0)+".csv"}:["input.xlsx"]
        var total=0
        for (url,name) in zip(urls,names) {
            let access=url.startAccessingSecurityScopedResource()
            defer {if access{url.stopAccessingSecurityScopedResource()}}
            let info=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            guard info.isRegularFile==true,let bytes=info.fileSize,bytes>0,bytes<=32*1024*1024,total+bytes<=128*1024*1024 else{throw StoreProblem("راجع حجم الملف ونوعه.")}
            total+=bytes
            _=try PayrollStore.digest(url,copyTo:root.appendingPathComponent(name))
        }
    }
}
struct FinanceCall:Sendable {
    let revision:LocalRevision?
    let month,page:String
    let command:FinanceCommand
    var fields:[String:String]=[:]
    var input:FinanceInput?
    struct Reply:Sendable {
        let page:FinancePage
        var session:LocalSession?
        var data,excel:Data?
    }
    func run(store:PayrollStore = .standard)throws->Reply {
        if revision != nil || command.op=="audit",input==nil,["accounts","account","payer","csv","zero","zeroEdit","refunds","refundOpen","refundFind","differences","refundProfile","refundEdit","refundPerson","refundMeta","refundNew","transfers","deferred","choose","bank","bankOpen","trust","trustPerson","leave","tax","taxReport","audit"].contains(command.op){
            let request=fields.merging(["operation":"finance","month":month,"page":page,"op":command.op,"id":command.id,"key":command.key]){_,fixed in fixed}
            return try ReportSession.shared.request(request,revision:revision,store:store){data,root in
                let result=try JSONDecoder().decode(FinancePage.self,from:data)
                if command.op=="taxReport",!result.changed,result.file=="html"{
                    let html=root.appendingPathComponent("out.html"),excel=root.appendingPathComponent("out.xlsx")
                    defer{try? FileManager.default.removeItem(at:html);try? FileManager.default.removeItem(at:excel)}
                    return Reply(page:result,data:try Data(contentsOf:html),excel:try Data(contentsOf:excel))
                }
                guard !result.changed,result.file.isEmpty else{throw StoreProblem.damaged}
                return Reply(page:result)
            }
        }
        let copy=try ScratchSpace(.ledger, revision: revision?.id)
        defer {withExtendedLifetime(copy){}}
        let root=copy.root
        func file(_ name:String)->URL {root.appendingPathComponent(name)}
        if let revision {try store.export(revision,to:file("base.zip"))}
        else if page=="audit",command.op=="auditReport",let demo=Bundle.main.url(forResource:"valid",withExtension:"zip"){
            try FileManager.default.copyItem(at:demo,to:file("base.zip"))
        }
        else if !["accounts","csv","trust","tax","leave"].contains(page){throw StoreProblem("افتح نسخة محفوظة أولاً.")}
        var body=fields
        if let input {
            for name in input.names {try FileManager.default.copyItem(at:input.root.appendingPathComponent(name),to:file(name))}
            body["filename"]=input.filename
        }
        body["operation"]="finance";body["month"]=month;body["page"]=page
        body["op"]=command.op;body["id"]=command.id;body["key"]=command.key
        try JSONEncoder().encode(body).write(to:file("request.json"))
        let result=try JSONDecoder().decode(FinancePage.self,from:MonthEngine.execute(root))
        try Task.checkCancellation()
        var reply=Reply(page:result)
        if result.changed{
            guard ["write","delete"].contains(command.mode) || command.op=="prepared" else{throw StoreProblem.damaged}
            reply.session=try store.install(copy.url,name:result.title,expected:revision?.id)
        }else if !result.file.isEmpty {
            guard ["pdf","html","xlsx","zip","csv"].contains(result.file) else{throw StoreProblem.damaged}
            reply.data=try Data(contentsOf:file("out."+result.file))
            if result.file != "xlsx",FileManager.default.fileExists(atPath:file("out.xlsx").path){
                reply.excel=try Data(contentsOf:file("out.xlsx"))
            }
        }
        return reply
    }
}

extension FinancePage {
    func printHTML(month:String,indices:[Int],query:String)->String {
        func safe(_ value:String)->String {
            value.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
                .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\n",with:"<br>")
        }
        let caption=indices.count==rows.count ? "": " · نتائج البحث عن "+safe(query)+" · "+String(indices.count)+" من "+String(rows.count)
        var html="""
        <!DOCTYPE html><html dir="rtl" lang="ar"><meta charset="utf-8">
        <style>
        @page{size:A4 landscape;margin:18pt 22pt 32pt}
        body{font:12pt 'Times New Roman';color:#111;margin:0}
        h2,p{text-align:center;margin:0 0 7pt}
        table{width:100%;border-collapse:collapse;table-layout:fixed}
        th,td{padding:4pt;border:0.7pt solid #333;overflow-wrap:anywhere}
        th{background:#eee} thead{display:table-header-group}
        tr{break-inside:avoid}td:first-child,td:last-child{text-align:center}
        </style><body><h2>\(safe(title)) · \(safe(month))\(caption)</h2>
        """
        if indices.count==rows.count {html+="<p>"+safe(info)+"</p>"}
        for warning in warnings{html+="<p>"+safe(warning)+"</p>"}
        html+="<table><thead><tr><th style='width:5%'>ت</th><th style='width:24%'>البيان</th><th>التفاصيل</th><th style='width:26%'>الحساب أو القيمة</th></tr></thead><tbody>"
        for (index,i) in indices.enumerated(){
            let r=rows[i]
            html+="<tr><td>\(index+1)</td><td>\(safe(r.title))</td><td>\(safe(r.detail))</td><td><bdi>\(safe(r.value))</bdi></td></tr>"
        }
        return html+"</tbody></table></body></html>"
    }
}
