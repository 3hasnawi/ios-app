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
    let copy:TemporaryBackup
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
        return try store.install(copy.url,name:"بيانات الماك · " + (staff ? "الملاك" : month),expected:expected)
    }
}

enum MonthEngine {
    static let extensions = ["xlsx","xls","csv","mdb","accdb"]
    private struct Result:Decodable {
        var error,change,month:String?
        var staff:Bool?
        var dropped:[String]?
    }
    static func prepare(_ update:MonthChange,input:URL?,base:LocalRevision?,before:PayrollSnapshot?,store:PayrollStore,tool:URL? = nil) throws -> MonthReview {
        try Task.checkCancellation()
        let copy = try TemporaryBackup()
        let root = copy.url.deletingLastPathComponent()
        func file(_ name:String)->URL { root.appendingPathComponent(name) }
        if let input {
            let granted = input.startAccessingSecurityScopedResource()
            defer { if granted { input.stopAccessingSecurityScopedResource() } }
            let ext = input.pathExtension.lowercased()
            let info = try input.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard extensions.contains(ext),info.isRegularFile == true,let size = info.fileSize,size > 0,
                size <= (["mdb","accdb"].contains(ext) ? 2_147_483_648 : 104_857_600) else {
                throw StoreProblem("تحقق من صيغة الملف وحجمه. الحد لملفات الجداول ١٠٠ ميبيبايت ولقواعد الملاك ٢ جيبيبايت.")
            }
            try CheckedArchive.checkSpace(for:UInt64(size),at:root)
            _ = try PayrollStore.digest(input,copyTo:file("input."+ext))
        }
        if let base { try store.export(base,to:file("base.zip")) }
        try JSONEncoder().encode(update).write(to:file("request.json"),options:.atomic)
        let data = try execute(root,tool:tool)
        let result = try JSONDecoder().decode(Result.self,from:data)
        guard let change = result.change,let month = result.month,let staff = result.staff,let dropped = result.dropped else { throw StoreProblem.damaged }
        try FileManager.default.removeItem(at:file("scratch"))
        let next = try PayrollSnapshot.open(copy.url)
        var details = [String](), sample = [String]()
        if staff {
            let rows = next.extra.pages[.people]?[""] ?? []
            details.append("الملاك السابق · " + String(try before?.lines(.people,month:"").count ?? 0))
            sample = rows.prefix(5).map { [$0.first,$0.second,$0.third].filter{!$0.isEmpty}.joined(separator:" · ") }
        } else {
            for kind in PayrollSnapshot.Kind.allCases {
                let old = before?.stats[kind]?[month], new = next.stats[kind]?[month]
                func summary(_ stats:MonthStats?) -> String {
                    String(stats?.count ?? 0)+" سجل · "+DeskLine.money(stats?.total ?? 0)+" د.ع."
                }
                details.append(kind.rawValue+"\nقبل    "+summary(old)+"\nبعد    "+summary(new))
                if update.operation == "import",let rows = next.records[kind]?[month] {
                    sample += rows.prefix(2).map { kind.rawValue+" · "+$0.name+" · "+DeskLine.money($0.amount.map{Decimal($0)}) }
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
