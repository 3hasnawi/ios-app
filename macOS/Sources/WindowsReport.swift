import SwiftUI
import PDFKit

struct WindowsReport:Sendable {
    let kind,month:String
    let revision:LocalRevision?
    var name="",compare="",entity=""
    struct Result:Decodable,Sendable {
        var items:[String]?
        var landscape,hasExcel:Bool?
        var html:String?
        var pdf,excel:Data?
    }
    func load(store:PayrollStore = .standard,mode:String="full")throws->Result {
        let fields=["operation":"report","kind":kind,"month":month,"name":name,"compare":compare,"entity":entity,"mode":mode]
        return try ReportSession.shared.request(fields,revision:revision,store:store){data,root in
            func file(_ name:String)->URL {root.appendingPathComponent(name)}
            var output=try JSONDecoder().decode(Result.self,from:data)
            if output.items != nil {return output}
            if mode != "excel" {
                if FileManager.default.fileExists(atPath:file("report.html").path){
                    output.html=try String(contentsOf:file("report.html"),encoding:.utf8)
                }else{output.pdf=try Data(contentsOf:file("report.pdf"))}
            }
            if FileManager.default.fileExists(atPath:file("report.xlsx").path){output.excel=try Data(contentsOf:file("report.xlsx"))}
            return output
        }
    }
    var cacheKey:String {
        let pieces=[revision?.id.uuidString ?? "demo",kind,month,name,compare,entity]
        return pieces.map{String($0.utf8.count)+"#"+$0}.joined()
    }
    @MainActor func document(_ output:Result,title:String)async throws->PersonDocument{
        let original:Data
        if let html=output.html {
            original=try await StatementPrinter(landscape:output.landscape==true).pdf(html)
        }else if let pdf=output.pdf {original=pdf}
        else{throw StoreProblem.damaged}
        let fixed=["salary","annual"].contains(kind)
        let footer=output.html==nil ? nil:(kind=="annual" ? "كشف الاستقطاعات":"( قيادة شرطة محافظة الانبار - قسم الحسابات )")
        let job=Task.detached(priority:.userInitiated){
            let text=try footer==nil ? original:PrintCopy.make(original,fixed:false,footer:footer)
            let printData=try fixed ? PrintCopy.make(original,fixed:true,footer:footer):text
            return (printData,text)
        }
        let (data,text)=try await withTaskCancellationHandler {try await job.value} onCancel:{job.cancel()}
        return PersonDocument(title:title.replacingOccurrences(of:"/",with:"-"),data:data,png:nil,excel:output.excel,selectable:fixed ? text:nil,excelRequest:output.hasExcel==true && output.excel==nil ? self:nil)
    }
}

struct ContractReports:View {
    let month:String
    let revision:LocalRevision?
    let periods:Set<Int>
    var periodKey:Int?=nil
    var body:some View {
        let current=periodKey ?? PayrollSnapshot.period(month)
        let year=current/100
        let count=periods.filter{$0/100==year}.count
        let expected=year==2023 ? 2:12
        let years=Set(periods.map{$0/100}).sorted(by:>)
        let monthly=HStack(spacing:8) {
            ReportButton(title:"كشف التسوية",request:.init(kind:"contracts",month:month,revision:revision))
                .disabled(month.isEmpty)
            ReportButton(title:"الكشف الشهري",request:.init(kind:"contractMonth",month:month,revision:revision))
                .disabled(!periods.contains(current))
                .help(periods.contains(current) ? month:"يتطلب اعتماد قائمة الشهر")
        }
        let annual=HStack(spacing:8) {
            ReportButton(title:count==expected ? "السنة كاملة":"الكشف السنوي",request:.init(kind:"contractYear",month:month,revision:revision,compare:String(year)))
                .disabled(count==0)
                .help("الأشهر المعتمدة فقط")
            ReportButton(title:"الإحصائيات",request:.init(kind:"contractStats",month:month,revision:revision),years:years)
                .disabled(years.isEmpty)
            if year>0 {
                Text("معتمد \(count) من \(expected)").font(.caption).foregroundStyle(.secondary)
            }
        }
        ViewThatFits(in:.horizontal) {
            HStack {monthly;annual}
            VStack(alignment:.leading) {monthly;annual}
        }
    }
}

@MainActor final class RecentReports {
    static let shared=RecentReports()
    private final class Entry {
        let document:PersonDocument
        let time=Date()
        init(_ document:PersonDocument){self.document=document}
    }
    private let entries=NSCache<NSString,Entry>()
    init(){entries.countLimit=8;entries.totalCostLimit=48*1024*1024}
    func get(_ input:WindowsReport)->PersonDocument? {
        guard let entry=entries.object(forKey:input.cacheKey as NSString),
              Int(entry.time.timeIntervalSince1970/60)==Int(Date().timeIntervalSince1970/60) else{return nil}
        return entry.document
    }
    func put(_ document:PersonDocument,_ input:WindowsReport){
        let bytes=document.data.count+(document.selectable?.count ?? 0)
        if bytes<=entries.totalCostLimit {entries.setObject(Entry(document),forKey:input.cacheKey as NSString,cost:bytes)}
    }
}

struct ReportButton:View {
    let title:String
    let request:WindowsReport
    var years:[Int]=[]
    @LocalState private var preview:PersonDocument?
    @LocalState private var job:Task<Void,Never>?
    @LocalState private var error:String?
    @LocalState private var choices:[String]=[]
    var body:some View {
        Group {
            if request.kind=="contractStats" {
                Menu {
                    ForEach(years,id:\.self){ year in
                        Button(String(year)){var selected=request;selected.compare=String(year);start(selected)}
                    }
                    Divider()
                    Button("كل السنوات"){start(request)}
                } label:{
                    if job != nil {ProgressView().controlSize(.small)}
                    else {Label(title,systemImage:"chart.pie")}
                }.fixedSize()
            } else {
                Button { start(request) } label:{
                    if job != nil {ProgressView().controlSize(.small)}
                    else {Label(title,systemImage:"doc.text")}
                }
            }
        }.disabled(job != nil)
        .sheet(item:$preview){PersonPreview(item:$0)}
        .confirmationDialog("اختر بند الراتب",isPresented:Binding(get:{!choices.isEmpty},set:{if !$0 {choices=[]}})){
            ForEach(choices,id:\.self){item in
                Button(item){var selected=request;selected.entity=item;start(selected)}
            }
        }
        .alert("تعذّر إعداد الكشف",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){
            Button("موافق"){}
        } message:{Text(error ?? "")}
        .task(id:request.revision?.id) {
            try? await Task.sleep(for:.milliseconds(160))
            guard !Task.isCancelled else{return}
            if !["salary","staff","fund","health","food"].contains(request.kind) {StatementPrinter.warm()}
            let revision=request.revision
            let task=Task.detached(priority:.utility){ReportSession.shared.prepare(revision)}
            await withTaskCancellationHandler {await task.value} onCancel:{task.cancel()}
        }
        .onDisappear {job?.cancel()}
    }
    private func start(_ input:WindowsReport){
        job=Task { @MainActor in
            defer {job=nil}
            do{
                if let doc=RecentReports.shared.get(input) {preview=doc;return}
                let task=Task.detached(priority:.userInitiated){try input.load(mode:"preview")}
                let output=try await withTaskCancellationHandler {try await task.value} onCancel:{task.cancel()}
                try Task.checkCancellation()
                if let items=output.items {choices=items;return}
                let label:String
                if input.kind=="contractYear" {label="ضمان العقود · "+(title=="السنة كاملة" ? title:"الأشهر المعتمدة")}
                else if input.kind.hasPrefix("contract") {label="ضمان العقود · "+title}
                else {label=title=="كشف الشهر الكامل" ? (Desk(rawValue:input.kind)?.title ?? title):title}
                let period:String
                switch input.kind {
                case "annual","contractYear":period=input.compare
                case "contractStats":period=input.compare.isEmpty ? "كل السنوات":input.compare
                default:period=input.month
                }
                let doc=try await input.document(output,title:[label,period].filter{!$0.isEmpty}.joined(separator:" · "))
                if !Task.isCancelled {RecentReports.shared.put(doc,input);preview=doc}
            }catch {if !Task.isCancelled {self.error=error.localizedDescription}}
        }
    }
}
