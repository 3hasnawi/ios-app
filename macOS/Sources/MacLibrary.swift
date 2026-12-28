import CoreGraphics
import Foundation
import CryptoKit
import SwiftData
import ZIPFoundation

enum DeskPDF: Codable, Sendable {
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

struct PersonLookup: Codable, Hashable, Sendable {
    enum Field: String, Codable, Sendable { case job, mother, iban }
    let field: Field
    let key: String

    static func column(_ title:String) -> Field? {
        switch ArabicText.matchKey(title).replacingOccurrences(of:"_",with:"") {
        case "الرقمالوظيفي","رقموظيفي","رقمالموظف","رقمالوظيفي","employeeid","employeenumber": .job
        case "اسمالام","اسمالامالكامل","اسمالامالثلاثي","mother","mothername": .mother
        case "iban","الايبان","ايبان","رقمالايبان","رقمايبان": .iban
        default: nil
        }
    }
    static func normalize(_ text:String) -> String {
        ArabicText.matchKey(ArabicText.latinDigits(text)).filter { $0.isLetter || $0.isNumber }
    }
    init?(_ field:Field, _ text:String) {
        guard text.utf8.count <= 1024 else {return nil}
        let value=Self.normalize(text)
        guard !value.isEmpty, value.contains(where:{$0 != "0"}),
              field == .mother ? value.contains(where:{$0.isLetter}) : value.contains(where:{$0.isNumber}) else {return nil}
        self.field=field
        key=value
    }
}

// Decode the exchange format before promoting a backup or offering it for transfer.
// A draft may have no rows, unfinished amounts or a payroll warning.
private struct ArchivedRefund: Decodable {
    struct Bank: Decodable { let name, bic: String }
    struct Template: Decodable {
        let id: UUID
        let title, header, number, recipient, subject, body, footer: String
        let firstSigner, secondSigner, thirdSigner, source, sourceName, account: String
    }
    struct Letter: Decodable {
        let header, number, recipient, first, second, third, footer: String
        let signatureOffset: Int
        let template: Template?
    }
    struct Letters: Decodable { let rafidain, otherBanks: Letter }
    enum Code: Decodable { case missingColumn, empty, conflicting, value(String) }
    struct Person: Decodable {
        let name, rank, workplace, iban, bank: String
        let payrollBIC: Code
    }
    struct Candidate: Decodable {
        let id: PersistentIdentifier
        let person: Person
        let month: String
    }
    struct Reference: Decodable { let computed, original: String }
    struct Row: Decodable {
        let candidate: Candidate
        let amount: String
        let recoveredReference: Reference?
    }
    let batchID: UUID
    let date: Date
    let source, payer, account: String
    let banks: [String: Bank]
    let letters: Letters
    let rows: [Row]
}

private struct ArchivedManualAmounts: Decodable {
    struct Item: Decodable { let id: UUID; let title: String; let category: String?; let amount: Decimal }
    let accumulatedLeave, employeeRewards, singleList: Decimal
    let customItems: [Item]?
    func validate(month: String) throws {
        func check(_ value: Decimal, _ title: String) throws {
            guard value >= 0, value <= 9007199254740991, Decimal(NSDecimalNumber(decimal: value).int64Value) == value else {
                throw StoreProblem("راجع مبلغ " + title + " لشهر " + month)
            }
        }
        try check(accumulatedLeave, "الإجازات المتراكمة")
        try check(employeeRewards, "مكافآت المنتسبين")
        try check(singleList, "القائمة المفردة")
        try check(accumulatedLeave + employeeRewards + singleList, "المجموع")
        guard let items = customItems else { return }
        var ids = Set<UUID>()
        var sum: Decimal = 0
        for item in items {
            let category = item.category ?? ""
            try check(item.amount, "البند المضاف")
            guard ids.insert(item.id).inserted, item.id != UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)),
                  !ArabicText.normalize(item.title).isEmpty, item.title.utf16.count <= 80, category.utf16.count <= 40,
                  [item.title, category].allSatisfy({ $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) && $0.rangeOfCharacter(from: .controlCharacters) == nil }),
                  item.amount > 0 else { throw BackupError.notBackup }
            sum += item.amount
        }
        guard sum == singleList else { throw BackupError.notBackup }
    }
}

struct MacLibrary: Sendable {
    var personLookups=[String:Set<PersonLookup>]()
    private var lookupColumns=[String:PersonLookup.Field]()
    private var skippedColumns=Set<String>()

    private mutating func indexPerson(_ name:String,_ title:String,_ text:String) {
        guard !text.isEmpty,!skippedColumns.contains(title) else {return}
        let cacheable=title.utf8.count<512 && lookupColumns.count+skippedColumns.count<4096
        guard let field=lookupColumns[title] ?? PersonLookup.column(title) else {
            if cacheable {skippedColumns.insert(title)}
            return
        }
        if cacheable {lookupColumns[title]=field}
        if let item=PersonLookup(field,text) {personLookups[name,default:[]].insert(item)}
    }

    var pages: [Desk:[String:[DeskLine]]] = [:]
    var periods: Set<String> = []
    var warnings: Set<String> = []
    var agencyCounts = [String:Int]()
    private var known: [Int:String] = [:]
    private var command: [String:[String:(Decimal,Int)]] = [:]
    private var trustCount: Int?
    private var trustVersion = 1
    private var approvalCount: Int?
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

    // Match the titles captured in this approval only. A later template or
    // another approval for the same month may refer to different amounts.
    static func approvalLines(_ record:[String:Any],status:String)->[DeskLine] {
        let rows=record.objects("rows")
        let files=record.objects("files").filter{$0.s("ext").lowercased()=="pdf"}
        func title(_ value:String)->String {value.trimmingCharacters(in:.whitespacesAndNewlines)}
        let counts=Dictionary(grouping:files,by:{title($0.s("title"))}).mapValues(\.count)
        var byBook=[String:[Object]]()
        var shared=Set<String>()
        for row in rows {
            let names=Set((row["books"] as? [String] ?? []).map(title).filter{!$0.isEmpty})
            for name in names where counts[name] != nil {
                if names.count>1 {shared.insert(name)}
                byBook[name,default:[]].append(row)
            }
        }
        var context=[String]()
        func stamp(_ key:String,_ label:String) {
            guard let seconds=record[key] as? NSNumber else{return}
            let formatter=DateFormatter()
            formatter.locale=Locale(identifier:"en_US_POSIX")
            formatter.timeZone=TimeZone(identifier:"Asia/Baghdad")
            formatter.dateFormat="yyyy/MM/dd HH:mm"
            context.append(label+"   "+formatter.string(from:Date(timeIntervalSince1970:seconds.doubleValue)))
        }
        stamp("approvedAt","الاعتماد")
        stamp("cancelledAt","الإلغاء")
        if !record.s("payer").isEmpty {context.append("الجهة الدافعة   "+record.s("payer"))}
        if !record.s("payerAccount").isEmpty {context.append("حساب الدافع   "+record.s("payerAccount"))}
        func totals(_ items:[Object],_ key:String)->Decimal? {
            guard !items.isEmpty else{return nil}
            var sum=Decimal.zero
            for item in items {
                guard let number=item[key] as? NSNumber,CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let amount=Decimal(string:number.stringValue,locale:Locale(identifier:"en_US_POSIX")) else{return nil}
                sum+=amount
            }
            return sum
        }
        func details(_ items:[Object])->[String] {
            let current=totals(items,"current"), deferred=totals(items,"deferred"), expected=totals(items,"expected")
            var lines=[String]()
            if let expected {lines.append("المطلوب   "+DeskLine.money(expected))}
            if let current {lines.append("الشاملة   "+DeskLine.money(current))}
            if let deferred {lines.append("المؤجلة   "+DeskLine.money(deferred))}
            if let expected,let current,let deferred {lines.append("الفرق   "+DeskLine.money(expected-current-deferred))}
            return lines
        }
        var summary=context
        if let current=totals(rows,"current"),let deferred=totals(rows,"deferred") {
            summary += ["الشاملة   "+DeskLine.money(current),"المؤجلة   "+DeskLine.money(deferred)]
            if let required=record.n("required"){summary.append("الفرق   "+DeskLine.money(required-current-deferred))}
        }
        summary += record["warnings"] as? [String] ?? []
        var lines=[DeskLine("الدفعة الشاملة","المطلوب",status,record.n("required"),note:summary.joined(separator:"\n"))]
        for file in files {
            guard let bytes=Data(base64Encoded:file.s("data")) else{continue}
            let name=title(file.s("title"))
            let items=byBook[name] ?? []
            var notes=[String]()
            var amount:Decimal?
            if items.isEmpty { notes.append("لم تُحفظ بنود مرتبطة بهذا الكتاب في الاعتماد.") }
            else if counts[name] != 1 {notes.append("تكرّر عنوان الكتاب في الاعتماد. لا يمكن تحديد مبلغ كل نسخة.")}
            else if shared.contains(name) {notes.append("بعض البنود مشتركة بين عدة كتب. لا يمكن تحديد حصة هذا الكتاب وحده.")}
            else {
                amount=totals(items,"current")
                if amount==nil {notes.append("مبلغ الشاملة غير مكتمل في البنود المحفوظة.")}
                notes += details(items)
            }
            notes += context
            if !items.isEmpty {
                notes.append("البنود المرتبطة · "+String(items.count))
                for row in items {
                    notes.append(row.s("title")+"   "+DeskLine.money(row.n("current")))
                    notes += row["notes"] as? [String] ?? []
                }
            }
            lines.append(DeskLine(file.s("title"),"PDF",status,amount,text:amount==nil ? "غير متاح":nil,
                                  note:notes.joined(separator:"\n"),pdf:.data(bytes)))
        }
        return lines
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
            for (title,text) in zip(values["headers"] ?? [],values["values"] ?? []) {
                indexPerson(r.name,title,text)
                guard mappedTitle(title) != nil else {continue}
                if text.isEmpty || text == "0" { fields[title] = 0 }
                else if let v = Decimal(string:text,locale:AppSettings.locale), text.allSatisfy({ $0.isASCII && $0.isNumber }) { fields[title] = v }
                else if let v = ArabicText.number(from:text) { fields[title] = MonthStats.decimal(v) }
            }
        }
        if let data = r.items, let items = try? decoder.decode([String:Decimal].self,from:data) {
            for (title,n) in items where fields[title] == nil && mappedTitle(title) != nil { fields[title] = n }
        }
        if let data = r.details, let details = try? decoder.decode([String:String].self,from:data) {
            for (title,text) in details {
                indexPerson(r.name,title,text)
                guard fields[title] == nil && mappedTitle(title) != nil else {continue}
                if let v = ArabicText.number(from:text) { fields[title] = MonthStats.decimal(v) }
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

    static func transferIndex(_ url:URL)throws->[String:[DeskLine]] {
        let archive=try Archive(url:url,accessMode:.read)
        let index=try CheckedArchive.Index(archive,backupURL:url)
        guard let entry=index["manifest.json"] else{throw BackupError.notBackup}
        let manifest=try JSONDecoder().decode(BackupFormat.Manifest.self,from:CheckedArchive.data(entry,from:archive,limit:8<<20))
        try manifest.validateFormat()
        var library=MacLibrary()
        try library.load(url,archive,index,[:],manifest,transfersOnly:true)
        return library.pages[.transfers] ?? [:]
    }

    mutating func load(_ url:URL, _ archive:Archive, _ index:CheckedArchive.Index,
                       _ hashes:[String:Data], _ manifest: BackupFormat.Manifest,transfersOnly:Bool=false,bookPage:Desk?=nil,verifiedPDFs:[String:(Data,Decimal)]=[:]) throws {
        let months = manifest.months
        let separate = manifest.version == 15 || (manifest.version >= 16 && manifest.salaryTrustEntries != nil)
        guard separate == (index["salary-trust.plist"] != nil),
              !separate || (manifest.salaryTrustEntries ?? -1) >= 0,
              manifest.version != 16 || (manifest.approvalCount ?? 0) > 0 else { throw BackupError.notBackup }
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
            if bookPage == .trust && path != "salary-trust.plist" {continue}
            if bookPage == .refunds && path != "refunds.jsonl" {continue}
            if bookPage == .archive && path != "books/index.json" {continue}
            if (bookPage == .custom || bookPage == .bank || bookPage == .transfers) && path != "settings.json" && path != "ledger-parts.json" {continue}
            if transfersOnly && path != "settings.json" && path != "ledger-parts.json" {continue}
            do {
                try Task.checkCancellation()
                if path.hasSuffix(".jsonl") {
                    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at:tmp) }
                    guard let item = index[path] else { throw BackupError.notBackup }
                    try CheckedArchive.write(item,from:archive,to:tmp,limit:2_147_483_648)
                    var records = 0, draft = false
                    var refundIDs = Set<String>()
                    var hash = SHA256()
                    try BackupLineReader.read(tmp,maxLineBytes:64_000_000,onChunk:{ hash.update(data:$0) }) { bytes in
                        try Task.checkCancellation()
                        try autoreleasepool {
                            guard let r = try json(bytes) as? Object else { throw BackupError.notBackup }
                            if path == "refunds.jsonl" && r.s("id") == "draft" {
                                guard !draft else { throw BackupError.notBackup }
                                draft = true
                            } else { records += 1 }
                            if path == "accounts.jsonl" {
                                guard ["entity","iban","branch","swift"].allSatisfy({r[$0] is String}),
                                      r["localAccount"] == nil || r["localAccount"] is NSNull || r["localAccount"] is String else { throw BackupError.notBackup }
                                add(.accounts,"",DeskLine(r.s("entity"),r.s("branch"),r.s("swift"),text:r.s("iban"),note:r.s("localAccount")))
                            } else if path == "staff.jsonl" {
                                guard ["name","mother","stat","unified","rank","status","workplace","details"].allSatisfy({r[$0] is String}),
                                      let details=Data(base64Encoded:r.s("details")) else { throw BackupError.notBackup }
                                indexPerson(r.s("name"),"اسم الأم",r.s("mother"))
                                if let sections=try? json(details) as? [Object] {
                                    for section in sections {
                                        for field in section.objects("fields") {
                                            indexPerson(r.s("name"),field.s("label"),field.s("value"))
                                        }
                                    }
                                }
                                add(.people,"",DeskLine(r.s("name"),r.s("rank"),r.s("workplace"),text:r.s("status"),note:[r.s("stat"),r.s("unified")].joined(separator:" · ")))
                            } else {
                                let id = r.s("id")
                                guard !id.isEmpty, refundIDs.insert(id).inserted,
                                      let bytes = Data(base64Encoded:r.s("contents")) else { throw BackupError.notBackup }
                                let batch = try JSONDecoder().decode(ArchivedRefund.self, from: bytes)
                                guard (-63113904000.0..<252423993600.0).contains(batch.date.timeIntervalSinceReferenceDate) else {
                                    throw StoreProblem("تاريخ دفعة إعادة المبالغ خارج النطاق.")
                                }
                                for line in batch.rows {
                                    let candidate = line.candidate, person = candidate.person
                                    add(.refunds,candidate.month,DeskLine(person.name,person.rank,id == "draft" ? "مسودة" : "محفوظ",text:line.amount,note:batch.source))
                                }
                            }
                        }
                    }
                    let expected = path == "staff.jsonl" ? manifest.staff : path == "accounts.jsonl" ? manifest.accounts : manifest.refundBatchCount
                    guard records == (expected ?? 0), path != "refunds.jsonl" || draft == manifest.hasRefundDraft else { throw BackupError.notBackup }
                    if let digest = hashes[path], Data(hash.finalize()) != digest { throw BackupError.notBackup }
                } else if path == "books/index.json" {
                    guard let books = try json(data(path)) as? [Object] else { throw BackupError.notBackup }
                    guard books.count == (manifest.books ?? 0) else { throw BackupError.notBackup }
                    var seen = Set<UUID>()
                    for book in books {
                        guard let id = UUID(uuidString:book.s("id")) else { throw BackupError.notBackup }
                        let name = "books/"+id.uuidString+".pdf"
                        guard seen.insert(id).inserted, let item = index[name], (1...60_000_000).contains(item.uncompressedSize) else { throw BackupError.notBackup }
                        guard !book.s("title").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                              !book.s("month").isEmpty,let pages=book["pages"] as? Int,pages>0 else {throw BackupError.notBackup}
                        // Only a matching PDF fingerprint and page count can reuse validation.
                        if verifiedPDFs[name]?.0 != hashes[name] || verifiedPDFs[name]?.1 != Decimal(pages) {
                            try autoreleasepool {
                                let pdf=try data(name,limit:60_000_000)
                                guard let provider=CGDataProvider(data:pdf as CFData),let document=CGPDFDocument(provider),
                                      document.numberOfPages==pages else {throw BackupError.notBackup}
                            }
                        }
                        add(.archive,book.s("month"),DeskLine(book.s("title"),book.s("month"),book.s("entity"),book.n("pages"),pdf:.file(url,name,hashes[name])))
                    }
                } else if path == "ledger-parts.json" {
                    guard let parts = try json(data(path)) as? [Object] else { throw BackupError.notBackup }
                    for (i,part) in parts.enumerated() where ["setting","settlement"].contains(part.s("kind")) {
                        if bookPage == .transfers && part.s("kind") == "setting" &&
                            !["monthlyTransferApprovalsV1","contractGuaranteeSettlementsV1","bankReconciliations"].contains(part.s("key")) {continue}
                        if bookPage == .bank && (part.s("kind") != "setting" || part.s("key") != "bankReconciliations") {continue}
                        if bookPage == .custom && (part.s("kind") != "setting" || part.s("key") != "customTransferTemplatesV1") {continue}
                        if transfersOnly && (part.s("kind") != "setting" || part.s("key") != "monthlyTransferApprovalsV1") {continue}
                        let size = (part["size"] as? NSNumber)?.intValue ?? 0
                        guard (1...128_000_000).contains(size) else { throw CheckedArchive.Failure.tooLarge }
                        try autoreleasepool {
                            var bytes = Data()
                            for j in 0..<((size+7_999_999)/8_000_000) {
                                bytes.append(try data("ledger-part-\(i)-\(j).bin",limit:8_000_000))
                            }
                            guard bytes.count == size else { throw BackupError.notBackup }
                            if part.s("kind") == "setting" { try setting(part.s("key"),bytes) }
                            else if let s = try json(bytes) as? Object { settlement(part.s("key"),s) }
                        }
                    }
                } else if path == "salary-trust.plist" {
                    let payload = try data(path)
                    // الملف الفارغ في الصيغة ١٧ يحيل إلى الدفتر المجزّأ.
                    if manifest.version != 17 || !payload.isEmpty {
                        try setting("salaryTrustLedgerV1",payload)
                    }
                } else {
                    if transfersOnly {
                        struct Selected:Decodable {let monthlyTransferApprovalsV1:Data?}
                        let selected=try JSONDecoder().decode(Selected.self,from:data(path))
                        if let bytes=selected.monthlyTransferApprovalsV1 {try setting("monthlyTransferApprovalsV1",bytes)}
                        continue
                    }
                    if bookPage == .transfers {
                        struct ApprovalSettings:Decodable {
                            let monthlyTransferApprovalsV1,contractGuaranteeSettlementsV1,bankReconciliations:Data?
                        }
                        let selected=try JSONDecoder().decode(ApprovalSettings.self,from:data(path))
                        if let bytes=selected.monthlyTransferApprovalsV1 {try setting("monthlyTransferApprovalsV1",bytes)}
                        if let bytes=selected.contractGuaranteeSettlementsV1 {try setting("contractGuaranteeSettlementsV1",bytes)}
                        if let bytes=selected.bankReconciliations {try setting("bankReconciliations",bytes)}
                        continue
                    }
                    if bookPage == .bank {
                        struct BankSettings:Decodable {let bankReconciliations:Data?}
                        let settings=try JSONDecoder().decode(BankSettings.self,from:data(path))
                        if let bytes=settings.bankReconciliations {try setting("bankReconciliations",bytes)}
                        continue
                    }
                    if bookPage == .custom {
                        struct Templates:Decodable {let customTransferTemplatesV1:Data?}
                        let settings=try JSONDecoder().decode(Templates.self,from:data(path))
                        if let bytes=settings.customTransferTemplatesV1 {try setting("customTransferTemplatesV1",bytes)}
                        continue
                    }
                    for (key,bytes) in try JSONDecoder().decode([String:Data].self,from:data(path)) {
                        do { try autoreleasepool {try setting(key,bytes)} } catch {
                            if key == "bankStatementManualAmounts" || key == "salaryTrustLedgerV1" || key == "monthlyTransferApprovalsV1" { throw error }
                            warnings.insert("تعذّرت قراءة بعض سجلات الإعدادات · "+key) }
                    }
                }
            } catch is CancellationError { throw CancellationError() }
            catch let problem as StoreProblem { throw problem }
            catch { throw BackupError.notBackup }
        }
        if bookPage == .transfers && approvalCount != manifest.approvalCount {throw BackupError.notBackup}
        if bookPage == .trust {
            guard separate, let trustCount, trustCount == manifest.salaryTrustEntries,
                  trustVersion < 2 || manifest.dataVersion >= 11,
                  manifest.dataVersion != 11 || trustVersion == 2 else {throw BackupError.notBackup}
        }
        if bookPage != nil {return}
        if transfersOnly {
            guard approvalCount==manifest.approvalCount else{throw BackupError.notBackup}
            return
        }
        let version = manifest.version >= 12 ? manifest.contentVersion ?? -1 : manifest.version
        guard approvalCount == manifest.approvalCount,
              manifest.version < 15 || separate == (trustCount != nil),
              manifest.salaryTrustEntries == nil || (trustCount ?? 0) == manifest.salaryTrustEntries,
              trustVersion < 2 || version >= 11,
              version != 11 || (trustVersion == 2 && trustCount == manifest.salaryTrustEntries)
        else { throw BackupError.notBackup }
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
        guard ["bankStatementManualAmounts","bankReconciliations","monthlyTransferApprovalsV1","contractGuaranteeSettlementsV1","salaryTrustLedgerV1","accumulatedLeavePaymentsV1","fundingExpenseApprovalsV1","bankCSVNamedBatchesV1","customTransferTemplatesV1","accountZeroFormV1"].contains(key) else { return }
        guard let bytes = try PropertyListSerialization.propertyList(from:plist,format:nil) as? Data else { throw BackupError.notBackup }
        if key == "bankStatementManualAmounts" {
            if bytes.isEmpty { return }
            for (month, amounts) in try JSONDecoder().decode([String: ArchivedManualAmounts].self, from: bytes) {
                try amounts.validate(month: month)
            }
            return
        }
        if key == "salaryTrustLedgerV1" {
            guard trustCount == nil else { throw BackupError.notBackup }
            if bytes.isEmpty { trustCount = 0; return }
        }
        if key == "monthlyTransferApprovalsV1" {
            guard approvalCount == nil else { throw BackupError.notBackup }
            if bytes.isEmpty { return }
            struct Header: Decodable { let id: UUID; let period: Int; let cancelledAt: Int64? }
            let records = try JSONDecoder().decode([Header].self, from:bytes)
            let active = records.filter { $0.cancelledAt == nil }
            guard Set(records.map(\.id)).count == records.count,
                  Set(active.map(\.period)).count == active.count else { throw BackupError.notBackup }
            approvalCount = records.count
        }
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
                for (field,title) in [("gross","الإجمالي"),("fund","الصندوق"),("bank","المصرف"),("tax","الضريبة"),("fiscal","الطابع المالي"),("judicial","الطابع العدلي"),("company","الشركة")] {
                    add(.tax,m,DeskLine(title,m,"سجل الأمانات",r.n(field)))
                }
            }
        case "monthlyTransferApprovalsV1":
            for r in object as? [Object] ?? [] {
                let m = r.s("month"), status = r.n("cancelledAt") == nil ? "معتمد" : "ملغى"
                for line in Self.approvalLines(r,status:status) { add(.transfers,m,line) }
                for row in r.objects("rows") {
                    let names = (row["books"] as? [String] ?? []).joined(separator:"، ")
                    add(.grouped,m,DeskLine(row.s("title"),status,names,row.n("current")))
                    if let n = row.n("deferred"), n != 0 { add(.deferred,m,DeskLine(row.s("title"),status,names,n)) }
                }
            }
        case "contractGuaranteeSettlementsV1":
            for (m,entry) in book { if let r = entry as? Object { settlement(m,r) } }
        case "salaryTrustLedgerV1":
            guard let entries = book["entries"] as? [Object] else { throw BackupError.notBackup }
            trustCount = entries.count
            trustVersion = book["version"] as? Int ?? 1
            for r in entries {
                let m = month((r["year"] as? NSNumber)?.intValue ?? 0,(r["month"] as? NSNumber)?.intValue ?? 0)
                guard let n = r.n("amount") else { continue }
                let paid = r["legacyPaid"] as? Bool == true ? n : r.objects("payments").compactMap { $0.n("amount") }.reduce(0,+)
                if r["reviewPending"] as? Bool == true {
                    add(.trust,m,DeskLine(r.s("name"),DeskLine.money(n),"—",text:"للمراجعة",note:r.s("note")))
                }else{
                    add(.trust,m,DeskLine(r.s("name"),DeskLine.money(n),DeskLine.money(paid),n-paid,note:r.s("note")))
                }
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
