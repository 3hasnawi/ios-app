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
        if entry.cashDetached == true { return tr("خارج الرصيد للمراجعة", "Excluded pending review") }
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
        var cashDetached: Bool? = nil
        var cashUnifiedId: String? = nil
        // Only the new, unpaid row is held. Its monthly transfer snapshot stays independent.
        var nameReviewIds: [String]? = nil
        var canDelete: Bool { nameReviewIds == nil && !legacyPaid && payments.isEmpty && (bookIds ?? []).isEmpty }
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
        var remaining: Int64 { cashDetached == true || nameReviewIds != nil ? 0 : amount - paid }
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
    struct CashMonth: Codable, Equatable, Sendable {
        var period: Int
        var rows: [Entry]
    }
    struct Cancellation: Codable, Equatable, Sendable, Identifiable {
        let entryId: String
        let name: String
        let year: Int
        let month: Int
        let payment: Payment
        let cancelledOn: String
        let reason: String
        let legacy: Bool
        let importedPaymentDate: String?
        var id: String { payment.id }
    }
    struct Ledger: Codable, Equatable, Sendable {
        var version: Int = 1
        var entries: [Entry] = []
        /// لم يُعتمد ملف الأمانات إلا بعد مراجعته بكامله؛ الاسم باقٍ لتوافق النسخ.
        var openingImported: Bool = false
        var cashMonths: [CashMonth]? = nil
        var cancelledPayments: [Cancellation]? = nil
        var hasTrustHistory: Bool { !entries.isEmpty || !(cancelledPayments ?? []).isEmpty || !(cashMonths ?? []).isEmpty }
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
        if let months = ledger.cashMonths {
            var periods = Set<Int>()
            for month in months {
                guard (firstCashMonth...220012).contains(month.period), (1...12).contains(month.period % 100),
                      periods.insert(month.period).inserted, month.rows.allSatisfy({
                          $0.year == month.period / 100 && $0.month == month.period % 100 && $0.payments.isEmpty &&
                          !$0.legacyPaid && !$0.reviewPending && $0.cashDetached != true && ($0.bookIds ?? []).isEmpty
                      }) else { throw invalid("قائمة تحويل الأمانات غير صالحة.") }
            }
            try validate(Ledger(entries: months.flatMap(\.rows)))
        }
        var ids = Set<String>(), keys = Set<String>(), payments = Set<String>()
        for c in ledger.cancelledPayments ?? [] {
            let p = c.payment
            guard UUID(uuidString: c.entryId) != nil, !c.name.isEmpty, c.name.utf16.count <= 300,
                  (1900...2200).contains(c.year), (1...12).contains(c.month), validDate(c.cancelledOn),
                  !c.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, c.reason.utf16.count <= 500,
                  (c.importedPaymentDate ?? "").utf16.count <= 300, UUID(uuidString: p.id) != nil,
                  payments.insert(p.id.lowercased()).inserted, (1...maximum).contains(p.amount),
                  p.bookNumber.utf16.count <= 150, p.note.utf16.count <= 2000,
                  p.bookDate.isEmpty || validDate(p.bookDate) else { throw invalid("سجل إلغاء الصرف غير صالح أو مكرر.") }
        }
        let held = ledger.entries.filter { $0.nameReviewIds != nil }
        if !held.isEmpty {
            let available = Set(ledger.entries.filter { $0.cashDetached == true && $0.paid > 0 }.map { "\($0.year)-\($0.month)|" + $0.id })
            for e in held {
                let ids = e.nameReviewIds ?? []
                guard e.reviewPending, e.cashDetached != true, !ids.isEmpty, Set(ids).count == ids.count,
                      ids.allSatisfy({ available.contains("\(e.year)-\(e.month)|" + $0) })
                else { throw invalid("ارتباط مراجعة اسم الأمانة غير صالح.") }
            }
        }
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
        result.cashMonths = existing.cashMonths
        result.cancelledPayments = existing.cancelledPayments
        var protected = old.filter { $0.value.locallyManaged == true || !$0.value.canDelete }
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
    static func cancelling(_ ledger: Ledger, entryID: String, paymentID: String, reason: String) throws -> Ledger {
        try validate(ledger)
        let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 500 else { throw invalid("اكتب سبب الإلغاء بحدود ٥٠٠ حرف.") }
        var result = ledger
        guard let i = result.entries.firstIndex(where: { $0.id == entryID }) else { throw invalid("تغيّر القيد.") }
        var e = result.entries[i]
        let original: Payment
        let legacy = e.legacyPaid
        if legacy && paymentID == "legacy" {
            original = Payment(id: UUID().uuidString, amount: e.amount, bookNumber: "", bookDate: "", note: "")
        } else if let index = e.payments.firstIndex(where: { $0.id == paymentID }) {
            original = e.payments.remove(at: index)
        } else { throw invalid("الحركة غير موجودة أو أُلغيت سابقاً.") }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(identifier: "Asia/Baghdad")
        date.dateFormat = "yyyy-MM-dd"
        let record = Cancellation(entryId: e.id, name: e.name, year: e.year, month: e.month,
            payment: original, cancelledOn: date.string(from: Date()), reason: text, legacy: legacy,
            importedPaymentDate: legacy ? e.importedPaymentDate : nil)
        result.cancelledPayments = (ledger.cancelledPayments ?? []) + [record]
        if legacy { e.legacyPaid = false; e.importedPaymentDate = nil }
        e.locallyManaged = true
        if e.cashDetached == true,
           let row = ledger.cashMonths?.first(where: { $0.period == e.year * 100 + e.month })?.rows.first(where: { $0.id == e.id }),
           e.paid <= row.amount {
            e.amount = row.amount
            e.name = row.name
            e.rank = row.rank
            e.workplace = row.workplace
            e.caseStatus = row.caseStatus
            e.cashDetached = nil
        }
        result.entries[i] = e
        if e.paid == 0 { releaseCandidate(e.id, in: &result) }
        try validate(result)
        return result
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
        init(report ledger: Ledger) {
            let lists = ledger.cashMonths ?? []
            matchedPeriods = Set(lists.map(\.period))
            let rows = lists.flatMap(\.rows)
            let current = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.amount) })
            report = ledger
            report.cashMonths = nil
            let periods = matchedPeriods
            report.entries.removeAll { periods.contains($0.year * 100 + $0.month) || $0.cashDetached == true }
            report.entries.append(contentsOf: rows)
            for e in ledger.entries where e.cashDetached == true {
                excluded.insert(e.id)
                let reason = current[e.id].map { "الاستحقاق الجديد \($0) · فرق الصرف \(abs(e.paid - $0))" } ?? "غير وارد في الكاش الجديد"
                warnings.append("\(monthLabel(e.year * 100 + e.month)) · \(e.name) · \(reason) · المصروف المحفوظ \(e.paid) · خارج الرصيد للمراجعة")
            }
        }
    }

    // Similarity only suggests candidates. A paid row never changes identity without a decision.
    static func possibleCorrection(_ old: Entry, _ fresh: Entry) -> Bool {
        if let a = old.cashUnifiedId, let b = fresh.cashUnifiedId, !a.isEmpty,
           a.contains(where: { $0 != "0" }), a == b { return true }
        let a = ArabicText.normalize(old.name).split(separator: " ")
        let b = ArabicText.normalize(fresh.name).split(separator: " ")
        let short = a.count <= b.count ? a : b
        let long = a.count <= b.count ? b : a
        guard short.count >= 2, long.count - short.count <= 1 else { return false }
        if long.count != short.count {
            var j = 0
            for word in long where j < short.count && word == short[j] { j += 1 }
            if j == short.count { return true }
        } else if short.count >= 4 && zip(short,long).filter({ $0 != $1 }).count == 1 { return true }
        let x = Array(short.joined()), y = Array(long.joined())
        guard abs(x.count-y.count) <= 1, min(x.count,y.count) >= 5 else { return false }
        let left = x.count <= y.count ? x : y, right = x.count <= y.count ? y : x
        let prefix = zip(left,right).prefix { $0 == $1 }.count
        if prefix == left.count { return true }
        if left.count < right.count { return left.dropFirst(prefix) == right.dropFirst(prefix+1) }
        if left.dropFirst(prefix+1) == right.dropFirst(prefix+1) { return true }
        return prefix+1 < left.count && left[prefix] == right[prefix+1] && left[prefix+1] == right[prefix]
            && left.dropFirst(prefix+2) == right.dropFirst(prefix+2)
    }

    private static func releaseCandidate(_ id: String, in ledger: inout Ledger) {
        for i in ledger.entries.indices {
            guard var ids = ledger.entries[i].nameReviewIds, ids.contains(id) else { continue }
            ids.removeAll { $0 == id }
            ledger.entries[i].nameReviewIds = ids.isEmpty ? nil : ids
            ledger.entries[i].reviewPending = !ids.isEmpty
        }
    }

    static func resolveName(_ ledger: Ledger, newID: String, oldID: String?) throws -> Ledger {
        try validate(ledger)
        let stale = invalid("تغيّرت مراجعة الاسم. افتح أمانات الشهر مجدداً.")
        guard let i = ledger.entries.firstIndex(where: { $0.id == newID }),
              let ids = ledger.entries[i].nameReviewIds else { throw stale }
        var result = ledger
        let fresh = ledger.entries[i]
        if let oldID {
            guard ids.contains(oldID), let j = ledger.entries.firstIndex(where: { $0.id == oldID }),
                  let m = ledger.cashMonths?.firstIndex(where: { $0.period == fresh.year*100 + fresh.month }),
                  let r = ledger.cashMonths?[m].rows.firstIndex(where: { $0.id == newID && key($0) == key(fresh) && $0.amount == fresh.amount })
            else { throw stale }
            var original = ledger.entries[j]
            original.name = fresh.name
            original.rank = fresh.rank
            original.workplace = fresh.workplace
            original.cashUnifiedId = fresh.cashUnifiedId ?? original.cashUnifiedId
            original.locallyManaged = true
            if !fresh.caseStatus.isEmpty { original.caseStatus = fresh.caseStatus }
            if !fresh.note.isEmpty && fresh.note != original.note {
                original.note = [original.note, fresh.note].filter { !$0.isEmpty }.joined(separator: "\n")
            }
            var books = original.bookIds ?? []
            for id in fresh.bookIds ?? [] where !books.contains(where: { $0.lowercased() == id.lowercased() }) { books.append(id) }
            if !books.isEmpty { original.bookIds = books }
            if original.paid <= fresh.amount && (!original.legacyPaid || original.amount == fresh.amount) {
                original.amount = fresh.amount
                original.cashDetached = nil
            }
            result.entries[j] = original
            result.entries.remove(at: i)
            result.cashMonths?[m].rows[r].id = oldID
            releaseCandidate(oldID, in: &result)
        } else {
            result.entries[i].reviewPending = false
            result.entries[i].nameReviewIds = nil
        }
        try validate(result)
        return result
    }

    static func addingCash(_ rows: [Entry], period: Int, to ledger: Ledger) throws -> Ledger {
        guard period >= firstCashMonth else { return ledger }
        try validate(ledger)
        let prior = Dictionary(uniqueKeysWithValues: ledger.entries.map { (key($0), $0) })
        var updates = [String: Entry]()
        var cash = [Entry]()
        for var entry in rows {
            let k = key(entry)
            guard entry.year == period / 100, entry.month == period % 100, updates[k] == nil else {
                throw invalid(tr("توجد قيود كاش مكررة أو من شهر مختلف.", "Duplicate cash entries or mismatched payroll month."))
            }
            entry.locallyManaged = true
            entry.automaticCash = true
            if var saved = prior[k] {
                entry.id = saved.id
                saved.cashUnifiedId = entry.cashUnifiedId ?? saved.cashUnifiedId
                if saved.paid > entry.amount || (saved.legacyPaid && saved.amount != entry.amount) {
                    saved.cashDetached = true
                } else {
                    saved.name = entry.name
                    saved.rank = entry.rank
                    saved.workplace = entry.workplace
                    saved.amount = entry.amount
                    saved.caseStatus = entry.caseStatus
                    saved.cashDetached = nil
                }
                updates[k] = saved
            } else { updates[k] = entry }
            cash.append(entry)
        }
        let missingPaid = ledger.entries.filter {
            $0.year * 100 + $0.month == period && $0.paid > 0 && updates[key($0)] == nil
        }
        for row in cash {
            let k = key(row)
            guard var target = updates[k], target.paid == 0,
                  prior[k] == nil || target.nameReviewIds != nil || (prior[k]?.cashDetached == true && !target.reviewPending)
            else { continue }
            let ids = missingPaid.filter {
                target.nameReviewIds?.contains($0.id) == true || possibleCorrection($0, row)
            }.map(\.id)
            target.nameReviewIds = ids.isEmpty ? nil : ids
            target.reviewPending = !ids.isEmpty
            updates[k] = target
        }
        var result = ledger
        result.entries = ledger.entries.compactMap { old in
            guard old.year * 100 + old.month == period else { return old }
            if let updated = updates[key(old)] { return updated }
            if old.automaticCash == true && old.canReconcileCash { return nil }
            var retained = old
            if retained.nameReviewIds != nil {
                retained.nameReviewIds = nil
                retained.reviewPending = false
                if retained.automaticCash == true && retained.canReconcileCash { return nil }
            }
            retained.cashDetached = true
            return retained
        }
        result.entries.append(contentsOf: cash.compactMap { prior[key($0)] == nil ? updates[key($0)] : nil })
        var lists = (ledger.cashMonths ?? []).filter { $0.period != period }
        lists.append(CashMonth(period: period, rows: cash))
        result.cashMonths = lists.sorted { $0.period < $1.period }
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
