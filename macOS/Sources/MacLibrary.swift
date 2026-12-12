import Foundation
import CryptoKit
import ZIPFoundation

enum DeskPDF: Sendable {
    case file(URL, String, Data?)
    case data(Data)
    func read() throws -> Data {
        switch self {
        case .data(let data): return data
        case let .file(url,path,expected):
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let archive = try Archive(url:url,accessMode:.read)
            let index = try CheckedArchive.Index(archive,backupURL:url)
            guard let item = index[path] else { throw BackupError.notBackup }
            let data = try CheckedArchive.data(item,from:archive,limit:60_000_000)
            if let expected, Data(SHA256.hash(data:data)) != expected { throw BackupError.notBackup }
            return data
        }
    }
}

private typealias Object = [String:Any]
private extension Dictionary where Key == String, Value == Any {
    func s(_ key:String) -> String { self[key] as? String ?? "" }
    func n(_ key:String) -> Decimal? { (self[key] as? NSNumber)?.decimalValue }
    func objects(_ key:String) -> [Object] { self[key] as? [Object] ?? [] }
    func obj(_ key:String) -> Object { self[key] as? Object ?? [:] }
}

struct MacLibrary: Sendable {
    var pages: [Desk:[String:[DeskLine]]] = [:]
    var periods: Set<String> = []
    var warnings: Set<String> = []
    var agencyCounts = [String:Int]()
    private var known: [Int:String] = [:]
    private var command: [String:[String:(Decimal,Int)]] = [:]
    private var size = 0
    private var titles = [String:Desk]()
    private var ignored = Set<String>()

    private mutating func mappedTitle(_ text:String) -> Desk? {
        if let found = titles[text] { return found }
        if ignored.contains(text) { return nil }
        let mapped = Self.kind(text)
        if text.utf8.count < 512 && titles.count+ignored.count < 4096 {
            if let mapped { titles[text] = mapped } else { ignored.insert(text) }
        }
        return mapped
    }

    private mutating func add(_ page: Desk, _ month:String, _ row:DeskLine) {
        guard size < 1_500_000 else { warnings.insert("تجاوزت بيانات الكشوف حد العرض. النتائج غير مكتملة."); return }
        var label = page.global ? "" : month
        if !label.isEmpty {
            let k = PayrollSnapshot.period(label)
            if k > 0 {
                if let saved = known[k] { label = saved } else { known[k] = label }
            }
            periods.insert(label)
        }
        pages[page, default:[:]][label, default:[]].append(row)
        size += 1
    }

    mutating func payroll(_ r: BackupFormat.EmployeeRecord) {
        var fields = [String:Decimal]()
        let decoder = JSONDecoder()
        if let raw = r.rawColumns, let values = try? decoder.decode([String:[String]].self,from:raw) {
            for (title,text) in zip(values["headers"] ?? [],values["values"] ?? []) where mappedTitle(title) != nil {
                if text.isEmpty || text == "0" { fields[title] = 0 }
                else if let v = Decimal(string:text,locale:AppSettings.locale), text.allSatisfy({ $0.isASCII && $0.isNumber }) { fields[title] = v }
                else if let v = ArabicText.number(from:text) { fields[title] = Decimal(v) }
            }
        }
        if let data = r.items, let items = try? decoder.decode([String:Decimal].self,from:data) {
            for (title,n) in items where fields[title] == nil && mappedTitle(title) != nil { fields[title] = n }
        }
        if let data = r.details, let details = try? decoder.decode([String:String].self,from:data) {
            for (title,text) in details where fields[title] == nil && mappedTitle(title) != nil {
                if let v = ArabicText.number(from:text) { fields[title] = Decimal(v) }
            }
        }
        var seen = Set<Desk>()
        for (name,n) in fields.sorted(by:{ $0.key < $1.key }) where n != 0 {
            guard let kind = mappedTitle(name), seen.insert(kind).inserted else { continue }
            if kind != .food {
                let title = kind == .command ? "النشاط الرياضي" : kind.title
                let old = command[r.month]?[title] ?? (0,0)
                command[r.month,default:[:]][title] = (old.0+n,old.1+1)
            }
            if kind != .command { add(kind,r.month,DeskLine(r.name,r.rank,r.workplace,n)) }
        }
    }

    private static func kind(_ title:String) -> Desk? {
        switch ArabicText.normalize(title) {
        case "صندوق الشهداء","صندوق شهداء الشرطه": .fund
        case "الرعايه الصحيه","رعايه صحيه": .health
        case "النشاط الرياضي","نشاط رياضي": .command
        case "شركه عراق الجوال","عراق الجوال": .food
        default: nil
        }
    }

    mutating func load(_ url:URL, _ archive:Archive, _ index:CheckedArchive.Index,
                       _ hashes:[String:Data], _ months:[String]) throws {
        for m in months { known[PayrollSnapshot.period(m)] = m }
        for (month,totals) in command {
            for (name,pair) in totals.sorted(by:{ $0.key < $1.key }) {
                add(.command,month,DeskLine(name,String(pair.1),"بنود الرواتب",pair.0))
            }
        }
        command.removeAll()
        func data(_ name:String, limit:UInt64 = 64_000_000) throws -> Data {
            guard let entry = index[name] else { throw BackupError.notBackup }
            let bytes = try CheckedArchive.data(entry,from:archive,limit:limit)
            if let hash = hashes[name], Data(SHA256.hash(data:bytes)) != hash { throw BackupError.notBackup }
            return bytes
        }
        func json(_ bytes:Data) throws -> Any { try JSONSerialization.jsonObject(with:bytes) }
        for path in ["accounts.jsonl","staff.jsonl","refunds.jsonl","books/index.json","settings.json","salary-trust.plist","ledger-parts.json"] where index[path] != nil {
            do {
                try Task.checkCancellation()
                if path.hasSuffix(".jsonl") {
                    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at:tmp) }
                    guard let item = index[path] else { throw BackupError.notBackup }
                    try CheckedArchive.write(item,from:archive,to:tmp,limit:2_147_483_648)
                    var hash = SHA256()
                    try BackupLineReader.read(tmp,maxLineBytes:64_000_000,onChunk:{ hash.update(data:$0) }) { bytes in
                        try Task.checkCancellation()
                        guard let r = try json(bytes) as? Object else { throw BackupError.notBackup }
                        if path == "accounts.jsonl" {
                            add(.accounts,"",DeskLine(r.s("entity"),r.s("branch"),r.s("swift"),text:r.s("iban"),note:r.s("localAccount")))
                        } else if path == "staff.jsonl" {
                            add(.people,"",DeskLine(r.s("name"),r.s("rank"),r.s("workplace"),text:r.s("status"),note:[r.s("stat"),r.s("unified")].joined(separator:" · ")))
                        } else if let bytes = Data(base64Encoded:r.s("contents")), let batch = try json(bytes) as? Object {
                            for line in batch.objects("rows") {
                                let candidate = line.obj("candidate"), person = candidate.obj("person")
                                add(.refunds,candidate.s("month"),DeskLine(person.s("name"),person.s("rank"),r.s("id") == "draft" ? "مسودة" : "محفوظ",text:line.s("amount"),note:batch.s("source")))
                            }
                        }
                    }
                    if let digest = hashes[path], Data(hash.finalize()) != digest { throw BackupError.notBackup }
                } else if path == "books/index.json" {
                    guard let books = try json(data(path)) as? [Object] else { throw BackupError.notBackup }
                    for book in books {
                        guard let id = UUID(uuidString:book.s("id")) else { throw BackupError.notBackup }
                        let name = "books/"+id.uuidString+".pdf"
                        guard index[name] != nil else { throw BackupError.notBackup }
                        add(.archive,book.s("month"),DeskLine(book.s("title"),book.s("month"),book.s("entity"),book.n("pages"),pdf:.file(url,name,hashes[name])))
                    }
                } else if path == "ledger-parts.json" {
                    guard let parts = try json(data(path)) as? [Object] else { throw BackupError.notBackup }
                    for (i,part) in parts.enumerated() where ["setting","settlement"].contains(part.s("kind")) {
                        let size = (part["size"] as? NSNumber)?.intValue ?? 0
                        guard (1...128_000_000).contains(size) else { throw CheckedArchive.Failure.tooLarge }
                        var bytes = Data()
                        for j in 0..<((size+7_999_999)/8_000_000) {
                            bytes.append(try data("ledger-part-\(i)-\(j).bin",limit:8_000_000))
                        }
                        guard bytes.count == size else { throw BackupError.notBackup }
                        if part.s("kind") == "setting" { try setting(part.s("key"),bytes) }
                        else if let s = try json(bytes) as? Object { settlement(part.s("key"),s) }
                    }
                } else if path == "salary-trust.plist" {
                    try setting("salaryTrustLedgerV1",data(path,limit:128_000_000))
                } else {
                    for (key,bytes) in try JSONDecoder().decode([String:Data].self,from:data(path)) {
                        do { try setting(key,bytes) } catch { warnings.insert("تعذّرت قراءة بعض سجلات الإعدادات · "+key) }
                    }
                }
            } catch is CancellationError { throw CancellationError() }
            catch { warnings.insert("بيانات غير مكتملة · " + path) }
        }
    }

    private mutating func settlement(_ month:String, _ r:Object) {
        guard let actual = r.n("actual"), let basis = r.n("basis") else { return }
        let total = r.objects("entries").reduce(basis) { $0 + ($1.n("revised") ?? 0) - ($1.n("original") ?? 0) }
        let status = r["approvedRows"] is [Object] ? "معتمد" : "تسوية"
        let count = DeskLine.money(r.n("count"))
        add(.contracts,month,DeskLine("مبلغ التحويل",status,count,actual))
        add(.contracts,month,DeskLine("مجموع الأسماء",status,count,total))
        add(.contracts,month,DeskLine("فرق التحويل",actual == total ? "مطابق" : "فرق",count,actual-total))
        let rows = r.objects("approvedRows")
        let paid = rows.compactMap { $0.n("paidWithholding") ?? $0.n("withheld") }
        if !paid.isEmpty && paid.count == rows.count {
            let five = paid.reduce(0,+)
            add(.contracts,month,DeskLine("التوقيفات 5٪",status,count,five))
            add(.contracts,month,DeskLine("حصة 12٪",status,count,rows.compactMap { $0.n("amount") }.reduce(0,+) - five))
        }
    }

    private mutating func setting(_ key:String, _ plist:Data) throws {
        guard ["bankReconciliations","monthlyTransferApprovalsV1","contractGuaranteeSettlementsV1","salaryTrustLedgerV1","accumulatedLeavePaymentsV1","fundingExpenseApprovalsV1","bankCSVNamedBatchesV1","customTransferTemplatesV1","accountZeroFormV1"].contains(key) else { return }
        guard let bytes = try PropertyListSerialization.propertyList(from:plist,format:nil) as? Data else { throw BackupError.notBackup }
        let object = try JSONSerialization.jsonObject(with:bytes)
        let book = object as? Object ?? [:]
        let labels = ["","كانون الثاني","شباط","آذار","نيسان","أيار","حزيران","تموز","آب","أيلول","تشرين الأول","تشرين الثاني","كانون الأول"]
        func month(_ y:Int,_ m:Int) -> String { (1...12).contains(m) ? labels[m]+" "+String(y) : "" }
        switch key {
        case "bankReconciliations":
            for p in book.objects("periods") {
                for r in p.objects("movements") {
                    let direction = r.s("direction") == "credit" ? "إيداع" : "سحب"
                    add(.bank,p.s("month"),DeskLine(r.s("description"),direction,r["matched"] as? Bool == true ? "مطابق" : "غير مطابق",r.n("amount")))
                }
            }
            for r in book.objects("taxMonths") {
                let period = (r["period"] as? NSNumber)?.intValue ?? 0
                let m = month(period/100,period%100)
                for (field,title) in [("gross","الإجمالي"),("fund","الصندوق"),("bank","المصرف"),("tax","الضريبة"),("fiscal","المالي"),("judicial","القضائي"),("company","الشركة")] {
                    add(.tax,m,DeskLine(title,m,"سجل الأمانات",r.n(field)))
                }
            }
        case "monthlyTransferApprovalsV1":
            for r in object as? [Object] ?? [] {
                let m = r.s("month"), status = r.n("cancelledAt") == nil ? "معتمد" : "ملغى"
                add(.transfers,m,DeskLine("الدفعة الشاملة","المطلوب",status,r.n("required"),note:(r["warnings"] as? [String] ?? []).joined(separator:" · ")))
                for f in r.objects("files") where f.s("ext").lowercased() == "pdf" {
                    if let bytes = Data(base64Encoded:f.s("data")) {
                        add(.transfers,m,DeskLine(f.s("title"),"PDF",status,pdf:.data(bytes)))
                    }
                }
                for row in r.objects("rows") {
                    let names = (row["books"] as? [String] ?? []).joined(separator:"، ")
                    add(.grouped,m,DeskLine(row.s("title"),status,names,row.n("current")))
                    if let n = row.n("deferred"), n != 0 { add(.deferred,m,DeskLine(row.s("title"),status,names,n)) }
                }
            }
        case "contractGuaranteeSettlementsV1":
            for (m,entry) in book { if let r = entry as? Object { settlement(m,r) } }
        case "salaryTrustLedgerV1":
            for r in book.objects("entries") {
                let m = month((r["year"] as? NSNumber)?.intValue ?? 0,(r["month"] as? NSNumber)?.intValue ?? 0)
                guard let n = r.n("amount") else { continue }
                let paid = r["legacyPaid"] as? Bool == true ? n : r.objects("payments").compactMap { $0.n("amount") }.reduce(0,+)
                add(.trust,m,DeskLine(r.s("name"),DeskLine.money(n),DeskLine.money(paid),n-paid,note:r.s("note")))
            }
        case "accumulatedLeavePaymentsV1":
            for r in book.objects("rows") {
                let label = r.s("month")
                let m = PayrollSnapshot.period(label) >= 190001 ? label : label+" "+String((r["year"] as? NSNumber)?.intValue ?? 0)
                add(.leave,m,DeskLine(r.s("name"),r.s("rank"),m,r.n("amount"),note:r.s("note")))
            }
        case "fundingExpenseApprovalsV1":
            var last = [String:Object]()
            for r in book.objects("records") { last[r.obj("snapshot").s("month")] = r }
            for (m,r) in last where r.n("revokedAt") == nil {
                for item in r.obj("snapshot").objects("rows") {
                    add(.funding,m,DeskLine(item.s("title"),"معتمد",m,item.n("amount")))
                }
            }
        case "bankCSVNamedBatchesV1":
            for b in book.objects("batches") {
                for r in b.objects("rows") { add(.csv,"",DeskLine(r.s("beneficiary"),r.s("bank"),b.s("name"),r.n("amount"),note:r.s("iban"))) }
            }
        case "customTransferTemplatesV1":
            for r in book.objects("templates") { add(.custom,"",DeskLine(r.s("title"),r.s("number"),r.s("recipient"),text:r.s("subject"),note:r.s("body"))) }
        case "accountZeroFormV1":
            for a in book["accounts"] as? [[String]] ?? [] where a.count >= 11 { add(.zero,"",DeskLine(a[3],a[5],a[4],text:a[10],note:a[7])) }
        default: break
        }
    }
}
