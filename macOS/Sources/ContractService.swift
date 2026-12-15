import Foundation

struct ContractMonth:Decodable,Sendable {
    struct Period:Decodable,Sendable {
        let key:Int,label:String,status:Int
    }
    struct Person:Decodable,Sendable {let name,place,amount:String}
    struct Offer:Decodable,Sendable {
        struct Line:Decodable,Sendable {
            let name,place,before,after,fiveBefore,fiveAfter,twelveBefore,twelveAfter:String
        }
        let remaining,adjustment:String
        let complete:Bool
        let lines:[Line]
    }
    let month,state,letter,actual,total,difference,general:String
    let uses,linked,editable,approved,canApprove,hasRecord,partial:Bool
    let periods:[Period],choices:[Person],history:[String],columns:[String],rows:[[String]],details:[String]
    let offer:Offer?
    let key:Int
    var years:[Int] {Set(periods.map{$0.key/100}+[key/100]).sorted(by:>)}
    var approvals:Set<Int> {Set(periods.filter{$0.status==3}.map{$0.key})}
    static let labels=["كانون الثاني","شباط","آذار","نيسان","أيار","حزيران","تموز","آب","أيلول","تشرين الأول","تشرين الثاني","كانون الأول"]
    func label(_ year:Int,_ n:Int)->String {
        let number=max(year==2023 ? 11:1,min(12,n))
        return periods.first{$0.key==year*100+number}?.label ?? Self.labels[number-1]+" "+String(year)
    }
}
struct ContractBank:Decodable,Sendable {
    let amount,calculated:String
    let count,missing:Int
    let stale,approved:Bool
}
struct ContractCall:Sendable {
    let revision:LocalRevision?
    let month:String
    var action="read"
    var fields:[String:String]=[:]
    var input:URL?
    struct Reply:Sendable {
        let data:Data
        let month:String
        let session:LocalSession?
        func decode<T:Decodable>(_ type:T.Type)throws->T {try JSONDecoder().decode(type,from:data)}
    }
    fileprivate struct Header:Decodable {let month:String}
    struct Preview:Decodable {let offer:ContractMonth.Offer?}
    func run(store:PayrollStore = .standard)throws->Reply {
        if ["read","preview","bankRead"].contains(action), input==nil {
            return try ContractReader().read(self,store:store)
        }
        let copy=try ScratchSpace(.ledger, revision: revision?.id)
        defer { withExtendedLifetime(copy) {} }
        let root=copy.root
        let base=root.appendingPathComponent("base.zip")
        if let revision {try store.export(revision,to:base)}
        else if action != "import" {
            guard action=="read",let demo=Bundle.main.url(forResource:"valid",withExtension:"zip") else{throw StoreProblem("افتح نسخة محفوظة أولاً.")}
            try FileManager.default.copyItem(at:demo,to:base)
        }
        if action=="import" {
            guard let input else {throw StoreProblem("اختر ملف الرواتب.")}
            let granted=input.startAccessingSecurityScopedResource()
            defer {if granted {input.stopAccessingSecurityScopedResource()}}
            let info=try input.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            guard info.isRegularFile==true,input.pathExtension.lowercased()=="xlsx",let bytes=info.fileSize,bytes>0,bytes<=104857600 else {
                throw StoreProblem("اختر ملف Excel بصيغة xlsx لا يتجاوز ١٠٠ ميبيبايت.")
            }
            try CheckedArchive.checkSpace(for:UInt64(bytes),at:root)
            _=try PayrollStore.digest(input,copyTo:root.appendingPathComponent("input.xlsx"))
        }
        var body=fields
        body["month"]=month
        body["action"]=action
        body["operation"]="contractDesk"
        try JSONEncoder().encode(body).write(to:root.appendingPathComponent("request.json"))
        let data=try MonthEngine.execute(root)
        let selected=try JSONDecoder().decode(Header.self,from:data).month
        try Task.checkCancellation()
        var session:LocalSession?
        if FileManager.default.fileExists(atPath:copy.url.path) && (revision != nil || action=="import") {
            session=try store.install(copy.url,name:"ضمان العقود · "+selected,expected:revision?.id)
        } else if !["read","preview","bankRead"].contains(action) {throw StoreProblem.damaged}
        return Reply(data:data,month:selected,session:session)
    }
}

struct ContractReader:Sendable {
    func read(_ call:ContractCall,store:PayrollStore = .standard)throws->ContractCall.Reply {
        guard ["read","preview","bankRead"].contains(call.action) else {throw StoreProblem.damaged}
        var fields=call.fields
        fields["operation"]="contractDesk"
        fields["action"]=call.action
        fields["month"]=call.month
        return try ReportSession.shared.request(fields,revision:call.revision,store:store){data,root in
            let backup=root.appendingPathComponent("backup.zip")
            let selected=try JSONDecoder().decode(ContractCall.Header.self,from:data).month
            var session:LocalSession?
            if let revision=call.revision,FileManager.default.fileExists(atPath:backup.path) {
                session=try store.install(backup,name:"ضمان العقود · "+selected,expected:revision.id)
            }
            return ContractCall.Reply(data:data,month:selected,session:session)
        }
    }
}
