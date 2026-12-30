import Foundation

/// دفتر الأمانات المشترك؛ المبالغ أعداد دينار صحيحة ولا تُحسب القيود المختلف عليها بصمت.
nonisolated enum SalaryTrust {
    static let settingsKey = "salaryTrustLedgerV1"
    static let firstCashMonth = 202611
    static let maximum: Int64 = 9_007_199_254_740_991

    enum PaymentFilter: String, CaseIterable, Identifiable, Sendable {
        case all, unfinished, unpaid, partial, paid, review
        static let choices: [Self] = [.paid, .unpaid, .partial]
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: tr("كل الحالات", "All statuses")
            case .unfinished: tr("غير مكتمل", "Not fully paid")
            case .unpaid: tr("غير مصروف", "Unpaid")
            case .partial: tr("مصروف جزئياً", "Partially paid")
            case .paid: tr("مصروف", "Paid")
            case .review: tr("للمراجعة", "Needs review")
            }
        }
        func includes(_ entry: Entry) -> Bool {
            if self == .all { return true }
            if entry.reviewPending { return self == .review }
            switch self {
            case .all: return true
            case .unfinished: return entry.remaining > 0
            case .unpaid: return entry.paid == 0
            case .partial: return entry.paid > 0 && entry.remaining > 0
            case .paid: return entry.remaining == 0
            case .review: return false
            }
        }
    }
    static func paymentStatus(_ entry: Entry) -> String {
        if entry.reviewPending { return PaymentFilter.review.title }
        if entry.remaining == 0 { return PaymentFilter.paid.title }
        if entry.paid > 0 { return PaymentFilter.partial.title }
        return PaymentFilter.unpaid.title
    }
    static func monthLabel(_ key: Int) -> String {
        let arabic = ["كانون الثاني", "شباط", "آذار", "نيسان", "أيار", "حزيران", "تموز", "آب", "أيلول", "تشرين الأول", "تشرين الثاني", "كانون الأول"]
        let english = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let index = key % 100 - 1
        guard (0..<12).contains(index) else { return "—" }
        return "\(AppSettings.isEnglish ? english[index] : arabic[index]) \(Num.digits(String(key / 100)))"
    }
    static func filtered(_ entries: [Entry], month: Int, status: PaymentFilter, search: String) -> [Entry] {
        filtered(entries, month: month, status: status, search: search, check: {})
    }
    static func filtered(_ entries: [Entry], month: Int, status: PaymentFilter, search: String,
                         check: () throws -> Void) rethrows -> [Entry] {
        let query = ArabicText.matchKey(search.trimmingCharacters(in: .whitespacesAndNewlines))
        // Apply the period before computing the same balance as the person row.
        let byPerson = PaymentFilter.choices.contains(status)
        var totals: [String: (paid: Int64, remaining: Int64)] = [:]
        var scoped: [(entry: Entry, key: String)] = []
        for entry in entries {
            try check()
            guard month == 0 || entry.year * 100 + entry.month == month else { continue }
            guard byPerson ? !entry.reviewPending : status.includes(entry) else { continue }
            let key = ArabicText.matchKey(entry.name)
            guard query.isEmpty || key.contains(query) else { continue }
            scoped.append((entry, key))
            if byPerson {
                let paid = entry.paid
                totals[key, default: (0, 0)].paid += paid
                totals[key, default: (0, 0)].remaining += entry.amount - paid
            }
        }
        return try scoped.compactMap { row -> Entry? in
            try check()
            guard let total = totals[row.key] else { return row.entry }
            let state: PaymentFilter = total.paid == 0 ? .unpaid : total.remaining == 0 ? .paid : .partial
            return state == status ? row.entry : nil
        }.sorted { ($0.year, $0.month, $0.name) > ($1.year, $1.month, $1.name) }
    }
    static func outstanding(_ entries: [Entry]) -> Int64 {
        entries.filter { !$0.reviewPending }.reduce(0) { $0 + $1.remaining }
    }

    struct Payment: Codable, Identifiable, Equatable, Sendable {
        var id: String
        var amount: Int64
        var bookNumber: String
        /// تاريخ مدني ميلادي yyyy-MM-dd، لا يتأثر بالمنطقة الزمنية.
        var bookDate: String
        var note: String
    }
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        var id: String
        var name: String
        var rank: String
        var workplace: String
        var year: Int
        var month: Int
        var amount: Int64
        /// الملاحظات من ملف الأمانات؛ اسم الحقل باقٍ لقراءة الدفاتر القديمة.
        var caseStatus: String
        var note: String
        var importedStatus: String
        var legacyPaid: Bool
        var reviewPending: Bool
        var payments: [Payment]
        /// روابط كتب الأرشيف فقط؛ لا تثبت الصرف ولا تغيّر الرصيد.
        var bookIds: [String]? = nil
        /// قيمة عمود تاريخ الصرف كما وردت في الملف؛ غيابها في النسخ القديمة مقبول.
        var importedPaymentDate: String? = nil
        /// Cash entries and local edits survive subsequent spreadsheet imports.
        var locallyManaged: Bool? = nil
        // nil in old backups. Only a known automatic row may be replaced on payroll replay.
        var automaticCash: Bool? = nil
        var canReconcileCash: Bool {
            automaticCash != false && locallyManaged == true && !legacyPaid && !reviewPending && payments.isEmpty &&
                (bookIds ?? []).isEmpty && [note,caseStatus,importedStatus,importedPaymentDate ?? ""].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        var displayNotes: String {
            [caseStatus, note].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: "\n")
        }
        var displayPaymentDate: String {
            return ([importedPaymentDate ?? ""] + payments.map(\.bookDate)).filter { !$0.isEmpty }
                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: "، ")
        }
        var paid: Int64 { legacyPaid ? amount : payments.reduce(0) { $0 + $1.amount } }
        var remaining: Int64 { amount - paid }
    }
    /// تجميع للعرض فقط؛ تبقى قيود الأشهر مستقلة في التخزين والتصدير.
    struct Person: Identifiable, Sendable {
        let id: String
        let entries: [Entry]
        var name: String { entries.first?.name ?? "" }
        var entryIDs: Set<String> { Set(entries.map(\.id)) }
        var total: Int64 { entries.reduce(0) { $0 + $1.amount } }
        var paid: Int64 { entries.filter { !$0.reviewPending }.reduce(0) { $0 + $1.paid } }
        var remaining: Int64 { SalaryTrust.outstanding(entries) }
        var reviewTotal: Int64 { entries.filter(\.reviewPending).reduce(0) { $0 + $1.amount } }
    }
    static func people(_ entries: [Entry]) -> [Person] {
        Dictionary(grouping: entries, by: { ArabicText.matchKey($0.name) }).map { nameKey, rows in
            Person(id: nameKey, entries: rows.sorted { ($0.year, $0.month, $0.id) > ($1.year, $1.month, $1.id) })
        }.sorted { $0.id < $1.id }
    }
    struct Ledger: Codable, Equatable, Sendable {
        var version: Int = 1
        var entries: [Entry] = []
        /// لم يُعتمد ملف الأمانات إلا بعد مراجعته بكامله؛ الاسم باقٍ لتوافق النسخ.
        var openingImported: Bool = false
    }
    static func invalid(_ text: String) -> NSError {
        NSError(domain: "SalaryTrust", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
    static func key(_ entry: Entry) -> String {
        "\(entry.year)-\(entry.month)|" + ArabicText.matchKey(entry.name)
    }
    static func validDate(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1900...2200).contains(y), (1...12).contains(m), (1...31).contains(d) else { return false }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = c.date(from: DateComponents(year: y, month: m, day: d)) else { return false }
        let actual = c.dateComponents([.year, .month, .day], from: date)
        return actual.year == y && actual.month == m && actual.day == d
    }
    static func validate(_ ledger: Ledger) throws {
        guard (1...2).contains(ledger.version) else { throw invalid(tr("دفتر الأمانات غير صالح أو من إصدار أحدث.", "The trust ledger is invalid or from a newer version.")) }
        var ids = Set<String>(), keys = Set<String>(), payments = Set<String>()
        var total: Int64 = 0
        for e in ledger.entries {
            guard UUID(uuidString: e.id) != nil, ids.insert(e.id.lowercased()).inserted,
                  !e.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  e.name.count <= 300, e.rank.count <= 150, e.workplace.count <= 300,
                  e.caseStatus.count <= 2000, e.note.count <= 2000, e.importedStatus.count <= 300,
                  (e.importedPaymentDate?.count ?? 0) <= 300,
                  (1900...2200).contains(e.year), (1...12).contains(e.month),
                  e.amount > 0, e.amount <= maximum, keys.insert(key(e)).inserted,
                  (!e.legacyPaid || e.payments.isEmpty), (!e.reviewPending || (!e.legacyPaid && e.payments.isEmpty)) else { throw invalid(tr("سجل أمانة غير صالح أو مكرر؛ لم تُحفظ التغييرات.", "A trust entry is invalid or duplicated; changes were not saved.")) }
            if ledger.version == 2 && e.locallyManaged != true {
                let state = importedDisposition(e.importedStatus)
                guard e.payments.isEmpty, e.legacyPaid == (state == .paid), e.reviewPending == (state == .review) else {
                    throw invalid(tr("حالة الأمانة لا تطابق الملف المستورد.", "The trust status does not match the imported file."))
                }
            }
            let bookIds = e.bookIds ?? []
            guard bookIds.count <= 100, bookIds.allSatisfy({ UUID(uuidString: $0) != nil }),
                  Set(bookIds.map { $0.lowercased() }).count == bookIds.count else {
                throw invalid(tr("روابط كتب الأمانة غير صالحة أو مكررة.", "Trust document links are invalid or duplicated."))
            }
            var paid: Int64 = 0
            for p in e.payments {
                guard UUID(uuidString: p.id) != nil, payments.insert(p.id.lowercased()).inserted,
                      p.amount > 0, p.amount <= e.amount,
                      p.bookNumber.count <= 150, p.note.count <= 2000,
                      (p.bookDate.isEmpty || validDate(p.bookDate)), paid <= e.amount - p.amount else {
                    throw invalid(tr("دفعة الصرف غير صالحة أو تتجاوز الرصيد.", "A payment is invalid or exceeds the balance."))
                }
                paid += p.amount
            }
            guard total <= maximum - e.amount else { throw invalid(tr("مجموع الأمانات يتجاوز الحد المدعوم.", "Trust total exceeds the supported limit.")) }
            total += e.amount
        }
    }
    enum ImportedDisposition: Equatable { case paid, unpaid, review }
    static func importedDisposition(_ raw: String) -> ImportedDisposition {
        let status = ArabicText.matchKey(raw)
        if ["صرف", "مصروف", "مصروف بالكامل", "تم الصرف"].map(ArabicText.matchKey).contains(status) { return .paid }
        if ["", "غير مصروف", "لم يصرف", "لم يتم الصرف"].map(ArabicText.matchKey).contains(status) { return .unpaid }
        return .review
    }
    /// الملف هو المرجع المالي؛ تبقى روابط الكتب فقط عند تطابق الشخص والشهر.
    static func replacing(with incoming: Ledger, existing: Ledger) throws -> Ledger {
        try validate(incoming); try validate(existing)
        guard incoming.version == 2, incoming.openingImported else {
            throw invalid(tr("اختر ملف أمانات صالحاً.", "Choose a valid trust spreadsheet."))
        }
        let old = Dictionary(uniqueKeysWithValues: existing.entries.map { (key($0), $0) })
        var result = incoming
        var protected = old.filter { $0.value.locallyManaged == true || !$0.value.payments.isEmpty }
        for index in result.entries.indices {
            if var managed = protected.removeValue(forKey: key(result.entries[index])) {
                managed.locallyManaged = true
                result.entries[index] = managed
                continue
            }
            if let saved = old[key(result.entries[index])] {
                result.entries[index].id = saved.id
                result.entries[index].bookIds = saved.bookIds
            }
        }
        for var entry in existing.entries where protected[key(entry)] != nil {
            entry.locallyManaged = true
            result.entries.append(entry)
        }
        try validate(result); return result
    }
    static func recordingPayments(in ledger: Ledger, personID: String, amounts: [String: Int64]) throws -> Ledger {
        var result = ledger
        var pending = amounts
        guard !pending.isEmpty else { throw invalid(tr("أدخل مبلغ صرف.", "Enter a payment.")) }
        for index in result.entries.indices {
            let entry = result.entries[index]
            guard let amount = pending.removeValue(forKey: entry.id) else { continue }
            guard ArabicText.matchKey(entry.name) == personID, !entry.reviewPending, amount > 0, amount <= entry.remaining else {
                throw invalid(tr("راجع مبالغ الصرف وأرصدة الأشهر.", "Check payment amounts and monthly balances."))
            }
            result.entries[index].payments.append(.init(id: UUID().uuidString, amount: amount, bookNumber: "", bookDate: "", note: ""))
            result.entries[index].locallyManaged = true
        }
        guard pending.isEmpty else { throw invalid(tr("تغيّرت القيود؛ أعد مراجعة الصرف.", "The entries changed; review the payout again.")) }
        try validate(result)
        return result
    }

    struct CashNames {
        private var names = Set<String>()
        private var repeated = Set<String>()
        mutating func record(_ name: String) {
            let k = ArabicText.matchKey(name)
            if !names.insert(k).inserted { repeated.insert(k) }
        }
        func check(_ cash: [Entry]) throws {
            if cash.contains(where: { repeated.contains(ArabicText.matchKey($0.name)) }) {
                throw invalid(tr("تكرر اسم منتسب كاش ضمن رواتب الشهر. راجع الاسم.", "Duplicate cash employee in this payroll month."))
            }
        }
    }
    // A projection for reporting only. Never save it over payments, notes or book links.
    struct CashCheck: Sendable {
        var report: Ledger
        var excluded = Set<String>()
        var warnings = [String]()
        var invalidPeriods = Set<Int>()
        var matchedPeriods = Set<Int>()
        mutating func match(_ rows: [Entry], period: Int) throws {
            guard period >= firstCashMonth else { return }
            var cash = [String:Entry]()
            for row in rows {
                guard row.year * 100 + row.month == period, cash.updateValue(row, forKey: key(row)) == nil else {
                    throw invalid("توجد قيود كاش مكررة أو من شهر مختلف.")
                }
            }
            try validate(Ledger(entries: rows))
            let label = monthLabel(period)
            for e in report.entries where e.year * 100 + e.month == period {
                let row = cash.removeValue(forKey: key(e))
                guard row?.amount != e.amount else { continue }
                let hide = row == nil && e.canReconcileCash
                if hide { excluded.insert(e.id) }
                let reason = row == nil ? "غير وارد في الكاش" : "اختلاف المبلغ"
                let status = e.paid > 0 ? "الصرف محفوظ" : hide ? "مستبعد من الرصيد" : "راجع القيد المحفوظ"
                warnings.append([label,e.name,reason,status].joined(separator:" · "))
            }
            if !cash.isEmpty { warnings.append(label + " · قيود كاش غير مسجلة بالدفتر: " + String(cash.count) + "، راجع استيراد الشهر.") }
            report.entries.removeAll { $0.year * 100 + $0.month == period }
            report.entries.append(contentsOf: rows)
            matchedPeriods.insert(period)
        }
    }

    static func addingCash(_ rows: [Entry], period: Int, to ledger: Ledger) throws -> Ledger {
        guard period >= firstCashMonth else { return ledger }
        let existing = Dictionary(uniqueKeysWithValues: ledger.entries.map { (key($0), $0) })
        var seen = Set<String>()
        var result = ledger
        for var entry in rows {
            let id = key(entry)
            guard entry.year * 100 + entry.month == period, seen.insert(id).inserted else {
                throw invalid(tr("توجد قيود كاش مكررة أو من شهر مختلف.", "Duplicate cash entries or mismatched payroll month."))
            }
            if let prior = existing[id] {
                guard prior.amount == entry.amount else {
                    throw invalid(tr("اختلف صافي الكاش عن الأمانة المحفوظة. راجع كشف الشهر.", "Cash net differs from the saved trust. Review the payroll month."))
                }
                continue
            }
            entry.locallyManaged = true
            entry.automaticCash = true
            result.entries.append(entry)
        }
        result.entries.removeAll { e in
            e.year * 100 + e.month == period && e.automaticCash == true && e.canReconcileCash && !seen.contains(key(e))
        }
        try validate(result)
        return result
    }

    /// يربط كتاباً بمجموعة في عملية واحدة دون تغيير المبالغ أو حالة الصرف.
    static func linking(_ ledger: Ledger, bookID: UUID, entries ids: Set<String>) throws -> Ledger {
        try validate(ledger)
        guard !ids.isEmpty, ids.isSubset(of: Set(ledger.entries.map(\.id))) else {
            throw invalid(tr("تغيّرت القيود؛ أعد اختيارها.", "Entries changed; select them again."))
        }
        var result = ledger
        for index in result.entries.indices where ids.contains(result.entries[index].id) {
            var links = result.entries[index].bookIds ?? []
            if !links.contains(where: { UUID(uuidString: $0) == bookID }) { links.append(bookID.uuidString) }
            result.entries[index].bookIds = links
        }
        try validate(result)
        return result
    }
    static func validateBooks(_ ledger: Ledger, available: Set<UUID>) throws {
        for entry in ledger.entries {
            for id in entry.bookIds ?? [] {
                guard let uuid = UUID(uuidString: id), available.contains(uuid) else {
                    throw invalid(tr("كتاب مرتبط بأحد قيود الأمانات غير موجود في الأرشيف؛ لم تُحفظ النسخة.", "A document linked to a trust entry is missing from the archive; the backup was not saved."))
                }
            }
        }
    }
    static func decode(_ data: Data) throws -> Ledger {
        if data.isEmpty { return Ledger() }
        let ledger: Ledger
        do { ledger = try JSONDecoder().decode(Ledger.self, from: data) }
        catch { throw invalid(tr("تعذّر قراءة دفتر الأمانات؛ لم تتغير البيانات.", "Could not read the trust ledger; data was not changed.")) }
        try validate(ledger)
        return ledger
    }
    static func encode(_ ledger: Ledger) throws -> Data {
        try validate(ledger)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(ledger)
    }
}
