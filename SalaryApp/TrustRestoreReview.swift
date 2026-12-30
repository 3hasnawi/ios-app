import Foundation
import ZIPFoundation
import CryptoKit

/// Compare the disbursement history, independently of payroll snapshots, ZIP dates and balances.
nonisolated struct TrustRestoreReview: Sendable {
    private struct Payment: Decodable {
        let id: String
        let amount: Int64
        let bookNumber, bookDate, note: String
    }
    private struct Entry: Decodable {
        let id, name: String
        let year, month: Int
        let amount: Int64
        let legacyPaid: Bool
        let importedPaymentDate: String?
        let payments: [Payment]
    }
    private struct Cancellation: Decodable {
        let entryId, name: String
        let year, month: Int
        let payment: Payment
        let cancelledOn, reason: String
        let legacy: Bool
        let importedPaymentDate: String?
    }
    private struct Ledger: Decodable {
        let entries: [Entry]
        let cancelledPayments: [Cancellation]?
    }
    private struct Movement: Hashable {
        let entry, payment: String
        let year, month: Int
        let amount: Int64
        let date, book, note: String
        let cancelledOn, reason: String?
        init(_ id: String, _ y: Int, _ m: Int, _ p: Payment, legacy: Bool = false,
             imported: String? = nil, cancellation: Cancellation? = nil) {
            entry = id.lowercased()
            payment = legacy && cancellation == nil ? "legacy" : p.id.lowercased()
            year = y
            month = m
            amount = p.amount
            date = legacy ? imported ?? "" : p.bookDate
            book = p.bookNumber
            note = p.note
            cancelledOn = cancellation?.cancelledOn
            reason = cancellation?.reason
        }
        func description(_ name: String) -> String {
            var text = "\(name) · استحقاق \(month)/\(year) · \(amount.formatted(.number.locale(Locale(identifier: "en_US")))) د.ع"
            if !date.isEmpty { text += "\nتاريخ الصرف أو الكتاب \(date)" }
            if !book.isEmpty { text += " · كتاب \(book)" }
            if let cancelledOn, let reason { text += "\nإلغاء بتاريخ \(cancelledOn) · \(reason)" }
            return text
        }
    }
    private static func movements(_ data: Data?) throws -> [(Movement, String)] {
        guard let data, !data.isEmpty else { return [] }
        let ledger = try JSONDecoder().decode(Ledger.self, from: data)
        var rows = [(Movement, String)]()
        for e in ledger.entries {
            if e.legacyPaid {
                let p = Payment(id: "", amount: e.amount, bookNumber: "", bookDate: "", note: "")
                rows.append((Movement(e.id, e.year, e.month, p, legacy: true, imported: e.importedPaymentDate), e.name))
            }
            for p in e.payments { rows.append((Movement(e.id, e.year, e.month, p), e.name)) }
        }
        for c in ledger.cancelledPayments ?? [] {
            rows.append((Movement(c.entryId, c.year, c.month, c.payment, legacy: c.legacy,
                                  imported: c.importedPaymentDate, cancellation: c), c.name))
        }
        return rows
    }
    struct Difference: Sendable {
        let title: String
        let lines: [String]
    }
    var differences = [Difference]()
    let payments, cancellations: [String]
    var needsDecision: Bool { !payments.isEmpty || !cancellations.isEmpty || !differences.isEmpty }
    var title: String { "مراجعة الفروقات قبل الاسترجاع" }
    var sections: [Difference] {
        differences + [Difference(title: "حركات صرف الأمانات", lines: payments),
                       Difference(title: "إلغاءات الصرف", lines: cancellations)].filter { !$0.lines.isEmpty }
    }
    var summary: String {
        let counts = sections.map { "\($0.title) · \($0.lines.count)" }.joined(separator: "\n")
        return "هذه البيانات المحلية ستُفقد أو تتغيّر عند الاستبدال. لا تُدمج النسختان.\n" + counts +
            (cancellations.isEmpty ? "" : "\nقد يعود صرف أُلغي سابقاً.")
    }
    var details: String {
        sections.map { $0.title + "\n" + $0.lines.joined(separator: "\n\n") }.joined(separator: "\n\n")
    }
    init(local: RestoreInventory, replacement: RestoreInventory) throws {
        try self.init(current: local.trust, incoming: replacement.trust)
        differences = local.losses(to: replacement)
    }
    init(current: Data?, incoming: Data?) throws {
        let restored = Set(try Self.movements(incoming).map(\.0))
        var paid = [String](), cancelled = [String]()
        for (row, name) in try Self.movements(current) where !restored.contains(row) {
            if row.cancelledOn == nil { paid.append(row.description(name)) }
            else { cancelled.append(row.description(name)) }
        }
        payments = paid
        cancellations = cancelled
    }

    static func unpack(_ plist: Data?) throws -> Data? {
        guard let plist else { return nil }
        guard let data = try PropertyListSerialization.propertyList(from: plist, format: nil) as? Data
        else { throw CheckedArchive.Failure.invalid }
        return data
    }

    #if os(macOS)
    static func ledger(at url: URL) throws -> Data? { try RestoreInventory.archive(url).trust }
    #endif
}

/// Fingerprint records, not ZIP dates, row order or a total that can hide a replacement.
nonisolated struct RestoreInventory: Sendable {
    typealias Object = [String: Any]
    private struct Record: Sendable {
        let label: String
        let digest: Data
    }
    static let trustKey = "salaryTrustLedgerV1"
    static let keys: Set<String> = [trustKey, "monthlyTransferApprovalsV1", "bankReconciliations",
        "customTransferTemplatesV1", "transferLetterCustomizations", "transferLetterEntityLinks",
        "bankStatementAccountName", "bankStatementIBAN", "bankStatementLocalAccount", "bankStatementBranch",
        "bankStatementManualAmounts", "transferIssuedConfirmations", "deductionNameReviewsV1", "contractTransferBatchesV1"]
    var trust: Data?
    private var months = [String: [String: [Data: Int]]]()
    private var items = [String: [String: Record]]()
    private var cashLists = [String: [String: Data]]()

    mutating func payroll(_ month: String, deduction: Bool, name: String, rank: String, place: String, note: String, amount: Double?) {
        let values = [name,rank,place,note,amount.map { String($0.bitPattern) } ?? ""]
        let digest = Data(SHA256.hash(data: Data(values.joined(separator: "\u{0}").utf8)))
        months[deduction ? "أشهر الاستقطاعات" : "أشهر الرواتب",default: [:]][month,default: [:]][digest,default: 0] += 1
    }

    private mutating func add(_ category: String, _ key: String, _ label: String, _ value: Any) throws {
        try Task.checkCancellation()
        let bytes = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys,.fragmentsAllowed,.withoutEscapingSlashes])
        items[category,default: [:]][key] = Record(label: label, digest: Data(SHA256.hash(data: bytes)))
    }
    private static func text(_ row: Object, _ key: String) -> String {
        if let n = row[key] as? NSNumber { return n.stringValue }
        return row[key] as? String ?? ""
    }
    private static func id(_ row: Object) -> String { text(row,"id").lowercased() }

    mutating func account(_ row: Object) throws {
        let entity = Self.text(row,"entity")
        let number = [Self.text(row,"iban"), Self.text(row,"localAccount")].first { !$0.isEmpty } ?? ""
        let label = entity + (number.isEmpty ? "" : " · ينتهي بـ " + number.suffix(4))
        try add("حسابات الجهات", entity, label, ["iban","localAccount","branch","swift"].map { Self.text(row,$0) })
    }
    mutating func books(_ index: Data, fingerprint: (UUID) throws -> Data) throws {
        guard let rows = try JSONSerialization.jsonObject(with: index) as? [Object] else { throw CheckedArchive.Failure.invalid }
        for row in rows {
            guard let uuid = UUID(uuidString: Self.id(row)) else { throw CheckedArchive.Failure.invalid }
            let label = Self.text(row,"month") + " · " + Self.text(row,"title")
            let hash = try fingerprint(uuid)
            try add("الكتب المؤرشفة", Self.id(row), label, [row,hash.base64EncodedString()] as [Any])
        }
    }

    mutating func settings(_ plists: [String: Data]) throws {
        for key in Self.keys {
            guard let raw = plists[key] else { continue }
            let object = try PropertyListSerialization.propertyList(from: raw, format: nil)
            if let text = object as? String {
                guard !text.isEmpty else { continue }
                let titles = ["bankStatementAccountName":"اسم الدافع","bankStatementIBAN":"آيبان الدافع",
                              "bankStatementLocalAccount":"حساب الدافع المحلي","bankStatementBranch":"فرع الدافع"]
                if let title = titles[key] { try add("إعدادات كشف البنك",key,title,text) }
                continue
            }
            guard let data = object as? Data, !data.isEmpty else { continue }
            if key == Self.trustKey { trust = data }
            guard let json = try? JSONSerialization.jsonObject(with: data) else {
                try add("بيانات محفوظة",key,"إعدادات أو سجل بصيغة سابقة",Data(SHA256.hash(data:data)).base64EncodedString())
                continue
            }
            let root = json as? Object ?? [:]
            switch key {
            case Self.trustKey:
                for var row in root["entries"] as? [Object] ?? [] {
                    // Active payments and cancellations have their own detailed comparison.
                    for field in ["payments","legacyPaid","importedPaymentDate"] { row.removeValue(forKey: field) }
                    let label = "\(Self.text(row,"month"))/\(Self.text(row,"year")) · \(Self.text(row,"name")) · \(Self.text(row,"amount")) د.ع"
                    try add("قيود الأمانات",Self.id(row),label,row)
                }
                for month in root["cashMonths"] as? [Object] ?? [] {
                    let period = Self.text(month,"period")
                    let rows = month["rows"] as? [Object] ?? []
                    var list = [String:Data]()
                    for row in rows {
                        let bytes = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
                        list[Self.id(row)] = Data(SHA256.hash(data: bytes))
                    }
                    cashLists[period] = list
                }
            case "monthlyTransferApprovalsV1":
                for row in json as? [Object] ?? [] where row["cancelledAt"] == nil || row["cancelledAt"] is NSNull {
                    let name = Self.text(row,"month"), amount = Self.text(row,"required")
                    try add("التحويلات المعتمدة",Self.text(row,"period"),"\(name) · \(amount) د.ع",row)
                }
            case "customTransferTemplatesV1":
                for row in root["templates"] as? [Object] ?? [] {
                    try add("قوالب الكتب",Self.id(row),Self.text(row,"title"),row)
                }
            case "transferLetterCustomizations":
                for (name,value) in root["individual"] as? Object ?? [:] {
                    try add("تخصيصات الكتب",name,"كتاب " + name,value)
                }
                for field in ["common","bankCommittee","wordReferenceHashes"] {
                    if let value = root[field] as? Object, !value.isEmpty {
                        try add("تخصيصات الكتب",field,field == "bankCommittee" ? "لجنة المصرف" : "إعدادات الكتب المشتركة",value)
                    }
                }
            case "contractTransferBatchesV1":
                for row in root["records"] as? [Object] ?? [] where row["removedFromHistory"] as? Bool != true {
                    let month = Self.text(row,"month")
                    try add("دفعات العقود",Self.id(row),month + " · " + Self.text(row,"held") + " د.ع",row)
                }
            case "deductionNameReviewsV1":
                for (month,value) in root {
                    for token in value as? [String] ?? [] {
                        try add("تأكيدات الأسماء المكررة", month + token, "شهر " + month, token)
                    }
                }
            case "transferIssuedConfirmations":
                for row in root["records"] as? [Object] ?? [] {
                    try add("تأكيدات التحويل", Self.id(row), Self.text(row,"month") + " · " + Self.text(row,"book"), row)
                }
            case "bankReconciliations":
                for var period in root["periods"] as? [Object] ?? [] {
                    let month = Self.text(period,"month"), id = Self.id(period)
                    let rows = period.removeValue(forKey:"movements") as? [Object] ?? []
                    let confirmed = period["confirmedAt"] != nil && !(period["confirmedAt"] is NSNull)
                    try add("فترات مطابقة البنك",id,month + (confirmed ? " · معتمدة" : ""),period)
                    for row in rows {
                        let label = "\(month) · \(Self.text(row,"description")) · \(Self.text(row,"amount")) د.ع"
                        try add("حركات كشف البنك",id + "/" + Self.id(row),label,row)
                    }
                }
                for row in root["taxMonths"] as? [Object] ?? [] {
                    let label = Self.text(row,"period")
                    try add("الأمانات الضريبية",label,label,row)
                }
            default:
                let titles = ["bankStatementManualAmounts":"المبالغ اليدوية للبنك", "transferLetterEntityLinks":"روابط الكتب"]
                let title = titles[key] ?? key
                if let rows = json as? [Object] {
                    for row in rows { try add(title,Self.id(row),Self.text(row,"month"),row) }
                } else {
                    for (name,value) in root { try add(title,name,name,value) }
                }
            }
        }
    }

    func losses(to next: Self) -> [TrustRestoreReview.Difference] {
        var result = [TrustRestoreReview.Difference]()
        for category in months.keys.sorted() {
            var lines = [String]()
            for (month,old) in months[category]! {
                let rows = next.months[category]?[month] ?? [:]
                let missing = old.reduce(0) { $0 + max(0, $1.value - (rows[$1.key] ?? 0)) }
                if missing > 0 {
                    lines.append(month + (rows.isEmpty ? " · سيُفقد الشهر بالكامل" : " · سجلات مفقودة أو متغيّرة") + " · \(missing)")
                }
            }
            if !lines.isEmpty { result.append(.init(title:category,lines:lines.sorted())) }
        }
        var changedLists = [String]()
        for (period, rows) in cashLists {
            guard let other = next.cashLists[period] else {
                changedLists.append("شهر \(period) · ستُفقد القائمة · \(rows.count) قيد")
                continue
            }
            let count = rows.filter { other[$0.key] != $0.value }.count
            if count > 0 { changedLists.append("شهر \(period) · قيود مفقودة أو متغيّرة · \(count)") }
        }
        if !changedLists.isEmpty { result.append(.init(title:"قوائم تحويل الأمانات",lines:changedLists.sorted())) }
        for category in items.keys.sorted() {
            var lines = [String]()
            for (key,old) in items[category]! {
                let incoming = next.items[category]?[key]
                guard incoming?.digest != old.digest else { continue }
                let after = incoming.flatMap { $0.label != old.label ? " ← " + $0.label : nil } ?? ""
                lines.append((incoming == nil ? "سيُفقد · " : "سيتغيّر · ") + old.label + after)
            }
            if !lines.isEmpty { result.append(.init(title:category,lines:lines.sorted())) }
        }
        return result
    }

    /// Move only a freshly verified temporary export, never a user's existing file.
    static func keepExport(_ temporary: URL, in folder: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HHmmss"
        let name = "محاسبي قبل الاسترجاع \(format.string(from: Date())) \(UUID().uuidString.prefix(8)).zip"
        let file = folder.appendingPathComponent(name)
        let expected = try hashFile(temporary)
        try Task.checkCancellation()
        try fm.moveItem(at: temporary, to: file)
        guard try hashFile(file) == expected else { throw CheckedArchive.Failure.invalid }
        return file
    }

    static func hashFile(_ url: URL) throws -> Data {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        while let chunk = try input.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return Data(hash.finalize())
    }
}

#if os(macOS)
extension RestoreInventory {
    static func archive(_ url: URL) throws -> Self {
        let zip = try Archive(url: url, accessMode: .read)
        let index = try CheckedArchive.Index(zip, backupURL: url)
        func read(_ name: String, _ limit: UInt64 = 64_000_000) throws -> Data {
            guard let entry = index[name] else { throw CheckedArchive.Failure.invalid }
            return try CheckedArchive.data(entry,from:zip,limit:limit)
        }
        var inventory = RestoreInventory()
        var settings = [String:Data]()
        if index["settings.json"] != nil {
            settings = try JSONDecoder().decode([String:Data].self,from:read("settings.json")).filter { keys.contains($0.key) }
        }
        if index["ledger-parts.json"] != nil {
            struct Part: Decodable { let kind, key: String; let size: Int }
            let parts = try JSONDecoder().decode([Part].self,from:read("ledger-parts.json",32_000_000))
            for (i,part) in parts.enumerated() where part.kind == "setting" && keys.contains(part.key) {
                guard part.size > 0, part.size <= 512_000_000 else { throw CheckedArchive.Failure.invalid }
                var data = Data()
                for j in 0..<((part.size+7_999_999)/8_000_000) {
                    data.append(try read("ledger-part-\(i)-\(j).bin",8_000_000))
                }
                guard data.count == part.size else { throw CheckedArchive.Failure.invalid }
                settings[part.key] = data
            }
        }
        if let entry = index["salary-trust.plist"], entry.uncompressedSize > 0 {
            settings[trustKey] = try read(entry.path)
        }
        try inventory.settings(settings)
        if index["accounts.jsonl"] != nil {
            for line in try read("accounts.jsonl").split(separator: 10) {
                guard let row = try JSONSerialization.jsonObject(with:Data(line)) as? Object else { throw CheckedArchive.Failure.invalid }
                try inventory.account(row)
            }
        }
        if index["books/index.json"] != nil {
            try inventory.books(read("books/index.json")) { id in
                guard let entry = index["books/"+id.uuidString+".pdf"] else { throw CheckedArchive.Failure.invalid }
                var hash = SHA256()
                try CheckedArchive.consume(entry,from:zip,limit:entry.uncompressedSize) { hash.update(data:$0) }
                return Data(hash.finalize())
            }
        }
        return inventory
    }
}
#endif
