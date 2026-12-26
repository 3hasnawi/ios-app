import Foundation

struct MonthChange:Codable,Sendable {
    var operation = "import"
    var month = ""
    var filename = ""
    var part = "both"
    var index = -1
    var original = ""
    var name = ""
    var rank = ""
    var place = ""
    var note = ""
    var amount = ""
}

struct MonthReview:Sendable {
    let copy:ScratchSpace
    let change:String
    let month:String
    let staff:Bool
    let dropped:[String]
    let details:[String]
    let sample:[String]
    let digest:String
    let expected:UUID?

    func save(to store:PayrollStore) throws -> LocalSession {
        guard try PayrollStore.digest(copy.url) == digest else { throw StoreProblem.damaged }
        return try store.install(copy.url,name:"بيانات الماك · " + (staff ? "الملاك" : month.isEmpty ? change : month),expected:expected)
    }
}

enum MonthEngine {
    static let extensions = ["xlsx","xls","csv","mdb","accdb","zip"]
    private struct Result:Decodable {
        var error,change,month,impact:String?
        var staff:Bool?
        var dropped:[String]?
    }
    struct Selection:Sendable {
        struct Info:Decodable,Sendable{
            let kind:String,period:Int
            var source:String?=nil
            var periodHint:String {
                switch source {
                case "column": "من أعمدة الفترة"
                case "heading": "من عنوان الجدول"
                case "sheet": "من اسم ورقة Excel"
                case "assumedYear": "السنة غير مذكورة. اقتُرحت السنة الحالية، راجعها قبل الاعتماد."
                case "conflict": "وجدنا فترات مختلفة. راجع الملف واختر شهراً واحداً لجميع صفوفه."
                default: period==0 ? "تعذّر تحديد الشهر. اختر الشهر والسنة يدوياً.":"من اسم الملف"
                }
            }
        }
        let copy:TemporaryBackup,url:URL,name:String,info:Info
        var needsMonth:Bool{["both","salary","deduction"].contains(info.kind)}
        var title:String{
            switch info.kind{
            case "salary":"الرواتب"
            case "deduction":"الاستقطاعات"
            case "trust":"أمانات الرواتب"
            case "references":"مراجع الكتب"
            case "staff":"الملاك"
            default:"الرواتب والاستقطاعات"
            }
        }
    }
    private static func stage(_ input:URL,root:URL)throws->URL{
        let granted = input.startAccessingSecurityScopedResource()
        defer { if granted { input.stopAccessingSecurityScopedResource() } }
        let ext = input.pathExtension.lowercased()
        let info = try input.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard extensions.contains(ext),info.isRegularFile == true,let size = info.fileSize,size > 0,
            size <= (["mdb","accdb"].contains(ext) ? 2_147_483_648 : 104_857_600) else {
            throw StoreProblem("تحقق من صيغة الملف وحجمه. الحد لملفات الجداول ١٠٠ ميبيبايت ولقواعد الملاك ٢ جيبيبايت.")
        }
        try CheckedArchive.checkSpace(for:UInt64(size),at:root)
        if ext=="zip",size>10_000_000{throw StoreProblem("حزمة مراجع الكتب تتجاوز ١٠ ملايين بايت.")}
        let staged=root.appendingPathComponent("input."+ext)
        _ = try PayrollStore.digest(input,copyTo:staged)
        return staged
    }
    static func inspect(_ file:URL)throws->Selection{
        let copy=try TemporaryBackup()
        let root=copy.url.deletingLastPathComponent()
        let url=try stage(file,root:root)
        let request=MonthChange(operation:"inspectMonth",filename:file.lastPathComponent)
        try JSONEncoder().encode(request).write(to:root.appendingPathComponent("request.json"))
        let info=try JSONDecoder().decode(Selection.Info.self,from:execute(root))
        return Selection(copy:copy,url:url,name:file.lastPathComponent,info:info)
    }
    static func prepare(_ update:MonthChange,input:URL?,base:LocalRevision?,before:PayrollSnapshot?,store:PayrollStore,tool:URL? = nil) throws -> MonthReview {
        try Task.checkCancellation()
        let copy = try ScratchSpace(.ledger, revision: base?.id)
        let root = copy.root
        func file(_ name:String)->URL { root.appendingPathComponent(name) }
        if let input { _=try stage(input,root:root) }
        if let base { try store.export(base,to:file("base.zip")) }
        try JSONEncoder().encode(update).write(to:file("request.json"),options:.atomic)
        let data = try execute(root,tool:tool)
        let result = try JSONDecoder().decode(Result.self,from:data)
        guard let change = result.change,let month = result.month,let staff = result.staff,let dropped = result.dropped else { throw StoreProblem.damaged }
        try FileManager.default.removeItem(at:file("scratch"))
        let next = try PayrollSnapshot.scan(copy.url,rowLimit:2,flush: { $0.pages.removeAll() })
        var details = [String](), sample = [String]()
        if let impact=result.impact,!impact.isEmpty{details.append(impact)}
        if staff {
            let rows = next.extra.pages[.people]?[""] ?? []
            details.append("الملاك السابق · " + String(try before?.lines(.people,month:"").count ?? 0))
            sample = rows.prefix(5).map { [$0.first,$0.second,$0.third].filter{!$0.isEmpty}.joined(separator:" · ") }
        } else if !month.isEmpty {
            for kind in PayrollSnapshot.Kind.allCases {
                let old = before?.stats[kind]?[month], new = next.stats[kind]?[month]
                func summary(_ stats:MonthStats?) -> String {
                    String(stats?.storedCount ?? 0)+" سجل · "+DeskLine.money(stats?.total ?? 0)+" د.ع."
                }
                details.append(kind.rawValue+"\nقبل    "+summary(old)+"\nبعد    "+summary(new))
                if update.operation == "import",let rows = next.records[kind]?[month] {
                    sample += rows.prefix(2).map { kind.rawValue+" · "+$0.name+" · "+DeskLine.money($0.amount.map{MonthStats.decimal($0)}) }
                }
            }
            if update.operation == "edit" {
                sample = [update.name+" · "+update.rank+" · "+update.place+" · "+update.amount]
            }
        }
        details.append(contentsOf:next.extra.warnings.sorted())
        return MonthReview(copy:copy,change:change,month:month,staff:staff,dropped:dropped,details:details,sample:sample,digest:try PayrollStore.digest(copy.url),expected:base?.id)
    }

    static func execute(_ root:URL,tool:URL? = nil) throws -> Data {
        func file(_ name:String)->URL { root.appendingPathComponent(name) }
        let process = Process()
        process.executableURL = tool ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MacLedger")
        process.arguments = [root.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.environment = ["HOME":root.path,"TMPDIR":root.path,"DOTNET_EnableDiagnostics":"0","DOTNET_CLI_TELEMETRY_OPTOUT":"1"]
        try Task.checkCancellation()
        try process.run()
        while process.isRunning {
            if Task.isCancelled { process.terminate(); process.waitUntilExit(); throw CancellationError() }
            Thread.sleep(forTimeInterval:0.08)
        }
        try Task.checkCancellation()
        guard let data = try? Data(contentsOf:file("result.json")),let result = try? JSONDecoder().decode(Result.self,from:data) else {
            throw StoreProblem("تعذّر تشغيل قارئ البيانات. تأكد من توفر مساحة كافية ومن اكتمال التطبيق.")
        }
        if let error = result.error { throw StoreProblem(error) }
        guard process.terminationStatus == 0 else { throw StoreProblem.damaged }
        return data
    }
}

extension MonthEngine {
    struct ImportFile:Identifiable,Sendable {
        static let labels=["كانون الثاني","شباط","آذار","نيسان","أيار","حزيران","تموز","آب","أيلول","تشرين الأول","تشرين الثاني","كانون الأول"]
        let id=UUID()
        let name:String
        let file:Selection?
        let error:String?
        var part:String
        var number:Int
        var year:Int
        init(_ url:URL)throws {
            name=url.lastPathComponent
            do {
                let selection=try MonthEngine.inspect(url)
                file=selection
                part=selection.info.kind
                error=nil
            }catch is CancellationError {throw CancellationError()}
            catch {
                self.error=error.localizedDescription
                file=nil
                part=""
            }
            let period=file?.info.period ?? 0
            number=period%100
            year=period==0 ? Calendar(identifier:.gregorian).component(.year,from:Date()):period/100
        }
        var period:Int {file?.needsMonth==true && (1...12).contains(number) ? year*100+number:0}
        var month:String {period==0 ? "":Self.labels[number-1]+" "+String(year)}
        var sections:[String]{part=="both" ? ["salary","deduction"]:[part]}
        var valid:Bool {
            guard let file,part==file.info.kind || (file.info.kind=="both" && ["salary","deduction"].contains(part)) else{return false}
            return !file.needsMonth || (period>0 && (1900...2200).contains(year))
        }
        static func duplicates(_ files:[Self])->Set<UUID> {
            var seen=[String:UUID](),result=Set<UUID>()
            for item in files where item.valid {
                for section in item.sections {
                    let key=section+String(item.period)
                    if let first=seen[key]{result.insert(first);result.insert(item.id)}
                    seen[key]=item.id
                }
            }
            return result
        }
    }
    private struct BatchRequest:Encodable {
        let operation="importBatch"
        let items:[MonthChange]
    }
    private struct BatchResult:Decodable {
        struct Summary:Decodable {let change,impact:String}
        let summaries:[Summary]
        let dropped:[String]
    }
    static func prepareBatch(_ files:[ImportFile],base:LocalRevision?,before:PayrollSnapshot?,store:PayrollStore)throws->MonthReview {
        guard !files.isEmpty,files.allSatisfy(\.valid) else{throw StoreProblem("راجع الملفات والأشهر المختارة.")}
        guard ImportFile.duplicates(files).isEmpty else{throw StoreProblem("تكرّر القسم للفترة نفسها. راجع الملفات المحددة.")}
        // Reference packs need an existing workspace, including on the first import.
        let ordered=files.filter{$0.part != "references"}+files.filter{$0.part=="references"}
        let copy=try ScratchSpace(.ledger, revision: base?.id)
        let root=copy.root
        var changes=[MonthChange]()
        for (index,item) in ordered.enumerated() {
            try Task.checkCancellation()
            guard let input=item.file else{throw StoreProblem.damaged}
            let target=root.appendingPathComponent("batch-"+String(index)+"."+input.url.pathExtension)
            // These are private, immutable staged files, never the user's originals.
            do {try FileManager.default.linkItem(at:input.url,to:target)}
            catch {try FileManager.default.copyItem(at:input.url,to:target)}
            changes.append(MonthChange(month:item.month,filename:item.name,part:item.part))
        }
        if let base {try store.export(base,to:root.appendingPathComponent("base.zip"))}
        try JSONEncoder().encode(BatchRequest(items:changes)).write(to:root.appendingPathComponent("request.json"),options:.atomic)
        let result=try JSONDecoder().decode(BatchResult.self,from:execute(root))
        guard result.summaries.count==ordered.count else{throw StoreProblem.damaged}
        try FileManager.default.removeItem(at:root.appendingPathComponent("scratch"))
        let next=try PayrollSnapshot.scan(copy.url,rowLimit:2,flush: { $0.pages.removeAll() })
        var details=[String](),sample=[String]()
        func summary(_ stats:MonthStats?)->String {
            String(stats?.storedCount ?? 0)+" سجل · "+DeskLine.money(stats?.total ?? 0)+" د.ع."
        }
        for (item,info) in zip(ordered,result.summaries) {
            try Task.checkCancellation()
            var lines=[item.name,info.change+(item.month.isEmpty ? "":" · "+item.month)]
            if item.part=="staff" {
                let staff=try next.lines(.people,month:"")
                let old=try before?.lines(.people,month:"").count ?? 0
                lines.append("قبل   "+String(old)+"   ·   بعد   "+String(staff.count))
                sample+=staff.prefix(3).map{"الملاك · "+$0.first+" · "+$0.third}
            }else if item.period>0 {
                for section in item.sections {
                    let kind:PayrollSnapshot.Kind=section=="salary" ? .salary:.deduction
                    guard let stats=next.stats[kind]?[item.month],stats.storedCount>0 else{throw StoreProblem("تعذّر التحقق من بيانات "+item.name+" لشهر "+item.month)}
                    lines.append(kind.rawValue+" · قبل   "+summary(before?.stats[kind]?[item.month])+"\nبعد   "+summary(stats))
                    if let rows=next.records[kind]?[item.month] {
                        sample+=rows.prefix(2).map{item.month+" · "+kind.rawValue+" · "+$0.name+" · "+DeskLine.money($0.amount.map{MonthStats.decimal($0)})}
                    }
                }
            }else if !info.impact.isEmpty {lines.append(info.impact)}
            details.append(lines.joined(separator:"\n"))
        }
        details+=next.extra.warnings.sorted()
        let latest=ordered.max{$0.period<$1.period}?.month ?? ""
        let title=files.count==1 ? result.summaries[0].change:"استيراد دفعة من "+String(files.count)+" ملفات"
        return MonthReview(copy:copy,change:title,month:latest,staff:latest.isEmpty && files.contains{$0.part=="staff"},dropped:result.dropped,details:details,sample:sample,digest:try PayrollStore.digest(copy.url),expected:base?.id)
    }
}
