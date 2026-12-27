import UniformTypeIdentifiers
import SwiftUI
import PDFKit

struct WindowsReport:Sendable {
    let kind,month:String
    let revision:LocalRevision?
    var name="",compare="",entity=""
    struct Result:Decodable,Sendable {
        var people:[ContractPaymentPerson]?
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
            if output.items != nil || output.people != nil {return output}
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
        try Task.checkCancellation()
        let original:Data
        if let html=output.html {
            original=try await StatementPrinter(landscape:output.landscape==true).pdf(html)
        }else if let pdf=output.pdf {original=pdf}
        else{throw StoreProblem.damaged}
        let employeeStatement=["annual","personRange"].contains(kind)
        // Keep the embedded glyphs and table rules in the default PDF and print job.
        let data:Data
        if output.html != nil{
            let footer=["contractPerson","contractShares"].contains(kind) ? "ضمان العقود":employeeStatement ? "كشف الاستقطاعات":"( قيادة شرطة محافظة الانبار - قسم الحسابات )"
            try Task.checkCancellation()
            let job=Task.detached(priority:.userInitiated){
                try PrintCopy.make(original,fixed:false,footer:footer)
            }
            data=try await withTaskCancellationHandler {try await job.value} onCancel:{job.cancel()}
        }else{data=original}
        return PersonDocument(title:title.replacingOccurrences(of:"/",with:"-"),data:data,png:nil,excel:output.excel,
                              offersFixedCopy:employeeStatement || kind=="salary",excelRequest:output.hasExcel==true && output.excel==nil ? self:nil)
    }
}

struct ContractReports:View {
    @LocalState private var paymentPicker=false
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
            Menu("المزيد"){Button("البحث في تسديدات كل السنوات"){paymentPicker=true}}.fixedSize()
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
        .sheet(isPresented:$paymentPicker) {
            ContractPaymentPicker(load:{
                let request=WindowsReport(kind:"contractPeople",month:month,revision:revision)
                return try await Task.detached(priority:.userInitiated){try request.load(mode:"preview").people ?? []}.value
            },month:month,revision:revision)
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
    func clear(){entries.removeAllObjects()}
    func get(_ input:WindowsReport)->PersonDocument? {
        guard let entry=entries.object(forKey:input.cacheKey as NSString),
              Int(entry.time.timeIntervalSince1970/60)==Int(Date().timeIntervalSince1970/60) else{return nil}
        return entry.document
    }
    func put(_ document:PersonDocument,_ input:WindowsReport){
        let bytes=document.data.count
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
        .sheet(item:$preview){ document in
            if request.kind=="contractPerson" {
                ContractSharePreview(original:document,load:{
                    let input=WindowsReport(kind:"contractShares",month:request.month,revision:request.revision,
                                            name:request.name,compare:request.compare,entity:request.entity)
                    if let cached=RecentReports.shared.get(input){return cached}
                    let output=try await Task.detached(priority:.userInitiated){try input.load(mode:"preview")}.value
                    let result=try await input.document(output,title:document.title+" · تفصيل النسب")
                    RecentReports.shared.put(result,input)
                    return result
                },content:{ PersonPreview(item:$0,contractShares:$1) })
            } else { PersonPreview(item:document) }
        }
        .confirmationDialog("اختر بند الراتب",isPresented:Binding(get:{!choices.isEmpty},set:{if !$0 {choices=[]}})){
            ForEach(choices,id:\.self){item in
                Button(item){var selected=request;selected.entity=item;start(selected)}
            }
        }
        .alert("تعذّر إعداد الكشف",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){
            Button("موافق"){}
        } message:{Text(error ?? "")}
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
                if input.kind=="personRange"{label="كشف استقطاعات "+input.name}
                else if input.kind=="homeDeductions"{label=input.name}
                else if input.kind=="agencies" && !input.entity.isEmpty{label=input.entity}
                else if input.kind=="contractPerson" {label="تسديدات ضمان العقود · "+input.name}
                else if input.kind=="contractYear" {label="ضمان العقود · "+(title=="السنة كاملة" ? title:"الأشهر المعتمدة")}
                else if input.kind.hasPrefix("contract") {label="ضمان العقود · "+title}
                else {label=title=="كشف الشهر الكامل" ? (Desk(rawValue:input.kind)?.title ?? title):title}
                let period:String
                switch input.kind {
                case "bankReconciliation":period=input.month+" · "+input.compare
                case "contractPerson":period=""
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

private struct DirectorateOptions: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        let title: String
        let count: Int
        let total: String?
    }
    let directorates: [Item]
}

struct DirectorateExportButton: View {
    let month: String
    let revision: LocalRevision
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Label("كل مديريات التنفيذ", systemImage: "tablecells")
        }.deskButtons(primary: true)
        .sheet(isPresented: $presented) {
            DirectorateExportSheet(month: month, revision: revision)
        }
    }
}

private struct DirectorateExportSheet: View {
    let month: String
    let revision: LocalRevision
    @Environment(\.dismiss) private var dismiss
    @State private var items: [DirectorateOptions.Item] = []
    @State private var selected: Set<String> = []
    @State private var loading = true
    @State private var exporting = false
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("كل مديريات التنفيذ", systemImage: "building.columns").font(.title2.bold())
                Spacer()
                Text(month).foregroundStyle(.secondary)
            }
            Text("استقطاعات الشهر كاملة · ورقة لكل مديرية ضمن ملف Excel واحد")
                .foregroundStyle(.secondary)
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                Text(issue ?? "لا توجد قيود فعّالة لمديريات التنفيذ في هذا الشهر.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("المحدد  \(selected.count) من \(items.count)").monospacedDigit()
                    Spacer()
                    Button(selected.count == items.count ? "إلغاء تحديد الكل" : "تحديد الكل") {
                        selected = selected.count == items.count ? [] : Set(items.map(\.title))
                    }
                }
                List(items, id: \.title) { item in
                    Toggle(isOn: Binding(get: { selected.contains(item.title) }, set: { active in
                        if active { selected.insert(item.title) } else { selected.remove(item.title) }
                    })) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.title).fontWeight(.medium)
                                Text("عدد القيود  \(item.count)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let total = item.total { Text(total+" د.ع").monospacedDigit() }
                            else { Text("راجع المبالغ").foregroundStyle(Color.reviewWarning) }
                        }
                    }.toggleStyle(.checkbox).padding(.vertical, 4)
                }.listStyle(.plain).clipShape(RoundedRectangle(cornerRadius: 12))
                if let issue { Text(issue).foregroundStyle(Color.reviewWarning) }
            }
            HStack {
                Button("إغلاق") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if exporting { ProgressView().controlSize(.small) }
                Button("تصدير Excel") { export() }.deskButtons(primary: true).disabled(selected.isEmpty)
            }
        }
        .padding(20).frame(width: 550, height: 500).background(DeskPalette.paper)
        .disabled(exporting).interactiveDismissDisabled(exporting)
        .onChange(of: selected) { _, _ in issue = nil }
        .task {
            defer { loading = false }
            let fields = ["operation":"report","kind":"directorateOptions","month":month]
            let source = revision
            do {
                let result: DirectorateOptions = try await letterTask {
                    try ReportSession.shared.request(fields,revision:source,store:.standard) { bytes,_ in
                        try JSONDecoder().decode(DirectorateOptions.self,from:bytes)
                    }
                }
                items = result.directorates
                selected = Set(items.map(\.title))
            } catch { issue = error.localizedDescription }
        }
    }

    private func export() {
        if let invalid = items.first(where: { selected.contains($0.title) && $0.total == nil }) {
            issue = "راجع مبالغ الاستقطاعات في " + invalid.title
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "xlsx") ?? .spreadsheet]
        panel.nameFieldStringValue = "قائمة مديريات التنفيذ - " + month + ".xlsx"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        issue = nil
        let names = selected.sorted(), source = revision, period = month
        Task {
            defer { exporting = false }
            do {
                try await letterTask {
                    let json = try JSONEncoder().encode(names)
                    let report = WindowsReport(kind:"directorateExcel",month:period,revision:source,compare:String(decoding:json,as:UTF8.self))
                    guard let data = try report.load(mode:"excel").excel, !data.isEmpty else { throw StoreProblem.damaged }
                    try data.write(to:url,options:.atomic)
                }
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }
}
