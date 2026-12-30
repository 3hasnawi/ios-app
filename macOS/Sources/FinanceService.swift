import Foundation

struct FinanceCommand:Decodable,Sendable {
    let title,op,id,key,mode:String
    init(_ op:String,id:String="",key:String=""){
        self.op=op;self.id=id;self.key=key;mode=["mergeAgency","mergeReference","foodSave","refundTemplateSave"].contains(op) ? "write":"";title=""
    }
}
struct FinancePage:Decodable,Sendable {
    struct Field:Decodable,Sendable {let key,title,value:String;let options:[String]?}
    struct LeaveFields:Decodable,Sendable {let rank,month,note:String;let year:Int}
    struct RefundDetail:Decodable,Sendable {
        struct Bank:Decodable,Sendable {let name,bic,total:String;let count:Int}
        let date,source,payer,account,total:String
        let count:Int
        let banks:[Bank]
    }
    struct TransferSummary:Decodable,Sendable {
        struct Allocation:Decodable,Sendable {
            let label,amount:String
            let pending:Bool
        }
        let distribution:[Allocation]?
        let allocated:String?
        struct Issue:Decodable,Sendable {
            let title,detail:String
            let targets:[FinanceCommand]
        }
        let required,covered,difference:String
        let direction:Int
        let issues:[Issue]
    }
    var transferSummary:TransferSummary?
    var refundBatch:RefundDetail?=nil
    struct Refund:Decodable,Sendable {let date,source,payrollMonth,names:String}
    struct TransferBook:Decodable,Sendable {
        let amount:String?
        let notes:[String]
    }
    struct Row:Decodable,Sendable {
        var transferBook:TransferBook?

        let title,detail,value:String
        let commands:[FinanceCommand]
        var amounts:[String]?=nil
        var trust:TrustBalance?=nil
        var leave:LeaveFields?=nil
        var refund:Refund?=nil
    }
    let title,info,file,marker:String
    var letterKind:String?=nil
    var letterId:UUID?=nil
    var refundTemplate:LetterDraft?=nil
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
    func publishPrepared(_ data:Data,to url:URL)throws->LocalSession {
        guard command.op=="prepared",revision != nil else{throw StoreProblem.damaged}
        return try PreparedExport.save(data,to:url){
            guard let updated=try run().session else{throw StoreProblem.damaged}
            return updated
        }
    }
    func run(store:PayrollStore = .standard)throws->Reply {
        let bankRead = ["bank","bankOpen","bankMove","bankPeriod","bankReview"].contains(command.op) && revision?.bookDigest != nil
        let bankWrite = ["bankPeriodSave","bankMoveSave","bankConfirm","bankUnlock","bankPost"].contains(command.op) && ["write","delete"].contains(command.mode)
        let transferWrite = page == "transfers" && ((command.op == "approve" && command.mode == "write") ||
            (command.op == "cancelApproval" && command.mode == "delete"))
        // Avoid rebuilding the full report index just to reopen the batch after each mutation.
        let directRead = bankRead || (page == "transfers" && revision?.bookDigest != nil &&
            ["transfers","review","differences","original"].contains(command.op))
        if revision != nil || command.op=="audit" || command.op=="auditReport",input==nil,usesReportWorker,!directRead {
            let request=fields.merging(["operation":"finance","month":month,"page":page,"op":command.op,"id":command.id,"key":command.key]){_,fixed in fixed}
            return try ReportSession.shared.request(request,revision:revision,store:store){data,root in
                let result=try JSONDecoder().decode(FinancePage.self,from:data)
                guard !result.changed else{throw StoreProblem.damaged}
                return try reply(result,root:root)
            }
        }
        let copy=try ScratchSpace(.ledger, revision: revision?.id)
        defer {withExtendedLifetime(copy){}}
        let root=copy.root
        func file(_ name:String)->URL {root.appendingPathComponent(name)}
        let settings=command.op=="bankSettingsSave"
        let trustWrite = page == "trust" && command.mode == "write" && ["trustSave","trustPaySave","trustCancelSave"].contains(command.op)
            && revision?.standaloneTrust == true
        let incremental=(trustWrite || command.op=="refundTemplateSave" || settings || bankWrite || transferWrite || directRead) && revision?.bookDigest != nil
        if let revision,incremental {try store.bookCopy(revision,to:file("base.zip"))}
        else if let revision {try store.export(revision,to:file("base.zip"))}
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
        if incremental {body["bookDigest"]=revision?.bookDigest}
        try JSONEncoder().encode(body).write(to:file("request.json"))
        if directRead {
            let result=try JSONDecoder().decode(FinancePage.self,from:MonthEngine.execute(root))
            guard !result.changed else{throw StoreProblem.damaged}
            return try reply(result,root:root)
        }
        if incremental,let revision {
            var result:FinancePage?
            let target:Desk = trustWrite ? .trust : transferWrite ? .transfers : (settings || bankWrite ? .bank : .refunds)
            let title = command.op == "approve" ? "اعتماد الدفعة الشاملة" : "إلغاء اعتماد الدفعة الشاملة"
            let name = trustWrite ? "أمانات الرواتب" : transferWrite ? title : (bankWrite ? "مطابقة المصرف" : (settings ? "إعدادات كشف البنك":"قالب كتاب الإعادة"))
            let session=try store.editBook(copy.url,name:name,revision:revision,page:target){
                let page=try JSONDecoder().decode(FinancePage.self,from:MonthEngine.execute(root))
                guard page.changed else{throw StoreProblem.damaged}
                result=page
            }
            guard let result else{throw StoreProblem.damaged}
            return Reply(page:result,session:session)
        }
        let result=try JSONDecoder().decode(FinancePage.self,from:MonthEngine.execute(root))
        try Task.checkCancellation()
        if result.changed{
            guard ["write","delete"].contains(command.mode) || command.op=="prepared" else{throw StoreProblem.damaged}
            return Reply(page:result,session:try store.install(copy.url,name:result.title,expected:revision?.id))
        }
        return try reply(result,root:root)
    }
    // Mirrors ReadOnlyFinance. Imports, saves and preparation markers require isolated transactions.
    private var usesReportWorker:Bool {
        switch command.op {
        case "trustExcel":return !command.key.isEmpty
        case "group":return command.key.isEmpty
        case "book":return command.key.isEmpty || command.key=="pdf"
        case "accounts","account","payer","csv","zero","zeroEdit","refunds","refundOpen","refundFind","differences","review",
             "refundProfile","refundEdit","refundPerson","refundMeta","refundNew","transfers","deferred","choose",
             "bank","bankSettings","bankOpen","trust","trustPerson","trustMovements","trustCancel","trustEdit","trustPay","trustReview","trustNew","leave","tax","audit","trustSelected","trustMonths","trustReport",
             "trustPersonReport","trustMonthly","trustPreview","trustBooks","taxReport","auditReport","bankReport",
             "zeroReport","csvReport","refundList","refundLetter","original":return true
        default:return false
        }
    }
    private func reply(_ result:FinancePage,root:URL)throws->Reply {
        guard !result.file.isEmpty else{return Reply(page:result)}
        guard ["pdf","html","xlsx","zip","csv"].contains(result.file) else{throw StoreProblem.damaged}
        let data=try Data(contentsOf:root.appendingPathComponent("out."+result.file))
        var excel:Data?
        let sheet=root.appendingPathComponent("out.xlsx")
        if result.file != "xlsx",FileManager.default.fileExists(atPath:sheet.path){
            excel=try Data(contentsOf:sheet)
        }
        return Reply(page:result,data:data,excel:excel)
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
        body{font:bold 11.5pt Arial;color:#182923;margin:0}
        h2,p{text-align:right;margin:0 0 7pt}h2{border-top:1.5pt solid #264b40;padding-top:6pt;color:#193c32;font-size:18pt}
        table{width:100%;border-collapse:collapse;table-layout:fixed}
        th,td{padding:2pt 4pt;height:20pt;border:1pt solid #4a6259;overflow-wrap:anywhere}
        th{background:#e4eee9;color:#18382d}tbody tr:nth-child(even){background:#f6f8f7} thead{display:table-header-group}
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
