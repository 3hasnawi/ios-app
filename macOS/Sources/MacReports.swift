import Foundation

enum Desk: String, CaseIterable, Identifiable, Sendable {
    case home, salary, deduction, directory, people, bank, transfers, archive, accounts
    case agencies, individual, history, audit, trust, funding, variance, contracts, command
    case health, fund, grouped, food, tax, leave, zero, csv
    case deferred, refunds, custom, settings
    var id: String { rawValue }
    static let reports: [Self] = [.agencies,.individual,.history,.bank,.transfers,.audit,.trust,.funding,
        .variance,.contracts,.command,.health,.fund,.grouped,.food,.tax,.leave,.zero,.csv]
    static let transferPages: [Self] = [.transfers,.deferred,.refunds,.custom]
    static let deductionPages: [Self] = [.deduction,.agencies,.individual,.history]
    static let defaults: [Self] = [.contracts,.transfers,.bank,.audit]
    var global: Bool { [.accounts,.people,.custom,.csv,.zero,.history,.individual,.settings,.directory].contains(self) }
    var columns: [String] {
        switch self {
        case .salary: ["الاسم","الرتبة","مكان العمل","الصافي"]
        case .deduction: ["الاسم","الرتبة","جهة التنفيذ","الاستقطاع"]
        case .individual,.history: ["الاسم","الشهر","جهة التنفيذ","الاستقطاع"]
        case .agencies: ["جهة التنفيذ","القيود","الحالة","المجموع"]
        case .audit: ["الاسم","الرتبة","سبب المراجعة","الصافي"]
        case .bank: ["وصف الحركة","الاتجاه","المطابقة","المبلغ"]
        case .transfers: ["الكتاب","نوع السجل","الحالة","المبلغ"]
        case .deferred: ["البند","الحالة","الكتب","المؤجل"]
        case .grouped: ["البند","الحالة","الكتب","الحالي"]
        case .refunds: ["الاسم","الرتبة","الحالة","الإعادة"]
        case .custom: ["اسم القالب","رقم الكتاب","المخاطب","الموضوع"]
        case .archive: ["عنوان الكتاب","الشهر","الجهة","الصفحات"]
        case .accounts: ["الجهة","الفرع","المصرف","IBAN"]
        case .people: ["الاسم","الرتبة","مكان العمل","الحالة"]
        case .funding: ["البند","الحالة","الشهر","المصروف"]
        case .variance: ["البند","السابق","الحالي","الفرق"]
        case .trust: ["الاسم","الأمانة","المدفوع","المتبقي"]
        case .contracts: ["السجل","الحالة","عدد العقود","المبلغ"]
        case .command: ["البند","القيود","المصدر","المجموع"]
        case .food,.fund,.health: ["الاسم","الرتبة","مكان العمل","الاستقطاع"]
        case .tax: ["البند","الشهر","المصدر","المبلغ"]
        case .leave: ["الاسم","الرتبة","الشهر","الدفعة"]
        case .zero: ["المصرف","الفرع","رقم الحساب","الرصيد"]
        case .csv: ["المستفيد","المصرف","الدفعة","المبلغ"]
        default: []
        }
    }
    var title: String { label.0 }
    var icon: String { label.1 }
    private var label: (String,String) {
        switch self {
        case .home: ("الرئيسية","house.fill")
        case .salary: ("الرواتب","wallet.pass.fill")
        case .deduction: ("الاستقطاعات","receipt.fill")
        case .directory: ("دليل الكشوف","square.grid.2x2.fill")
        case .people: ("الملاك","person.3.fill")
        case .bank: ("كشف البنك","building.columns.fill")
        case .transfers: ("التحويلات المالية","arrow.left.arrow.right")
        case .archive: ("الأرشيف","folder.fill")
        case .accounts: ("حسابات IBAN","creditcard.fill")
        case .agencies: ("جهات التنفيذ","building.2.fill")
        case .individual: ("استقطاعات منتسب","person.text.rectangle.fill")
        case .history: ("بحث الاستقطاعات","doc.text.magnifyingglass")
        case .audit: ("تدقيق الرواتب","checklist")
        case .trust: ("أمانات الرواتب","lock.shield.fill")
        case .funding: ("المصروفات","banknote.fill")
        case .variance: ("فروقات المصروفات","chart.bar.xaxis")
        case .contracts: ("ضمان العقود 17٪","doc.text.fill")
        case .command: ("استقطاعات القيادة","list.clipboard.fill")
        case .health: ("الرعاية الصحية","heart.text.square.fill")
        case .fund: ("صندوق الشهداء","shield.fill")
        case .grouped: ("تنفيذات مجمعة","square.stack.3d.up.fill")
        case .food: ("شركة عراق الجوال","fork.knife")
        case .tax: ("أمانات ضريبية","percent")
        case .leave: ("الإجازات المتراكمة","calendar.badge.clock")
        case .zero: ("تصفير حساب","doc.badge.clock")
        case .csv: ("حوالات CSV","tablecells.fill")
        case .deferred: ("الدفعات المؤجلة","clock.fill")
        case .refunds: ("إعادة المبالغ","arrow.uturn.backward.circle.fill")
        case .custom: ("كتب مخصصة","doc.richtext.fill")
        case .settings: ("الإعدادات","gearshape.fill")
        }
    }
}

struct DeskLine: Codable, Sendable, Identifiable {
    var id = 0
    let first, second, third, last, note: String
    let value: Decimal?
    var pdf: DeskPDF?
    init(_ a: String, _ b: String, _ c: String, _ amount: Decimal? = nil,
         text: String? = nil, note: String = "", pdf: DeskPDF? = nil) {
        first = a; second = b; third = c; value = amount; self.pdf = pdf
        last = text ?? DeskLine.money(amount)
        self.note = note
    }
    static func money(_ n: Decimal?) -> String {
        guard let n else { return "—" }
        return n.formatted(.number.precision(.fractionLength(0...3)).locale(AppSettings.locale))
    }
}

struct MonthStats: Codable, Sendable {
    init(count:Int,missing:Int,total:Decimal){self.count=count;self.missing=missing;self.total=total}
    let count, missing: Int
    let total: Decimal
    init(_ rows: [PayrollSnapshot.Row]) {
        count = rows.count
        missing = rows.reduce(0) { $0 + ($1.amount == nil ? 1 : 0) }
        total = rows.reduce(Decimal.zero) { $0 + Decimal($1.amount ?? 0) }
    }
    var amount: String { DeskLine.money(count > 0 && missing == 0 ? total : nil) }
}

extension PayrollSnapshot {
    func report(_ page: Desk, month: String, compare: String, query: String) throws -> [DeskLine] {
        let key = Self.key(query)
        var output: [DeskLine] = []
        func append(_ line: DeskLine) {
            var row = line
            row.id = output.count
            output.append(row)
        }
        switch page {
        case .salary,.deduction,.history,.individual,.audit:
            let kind: Kind = page == .salary || page == .audit ? .salary : .deduction
            if page == .individual && key.isEmpty { return [] }
            for period in page.global ? months : [month] {
                let matches = try filter(month: period, kind: kind, query: query)
                for r in matches {
                    try Task.checkCancellation()
                    if page == .audit {
                        guard r.amount == nil || (r.amount ?? 0) <= 0 || r.name.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                        let reason = r.amount == nil ? "صافي غير مسجل" : ((r.amount ?? 0) <= 0 ? "صافي صفري أو سالب" : "اسم فارغ")
                        append(DeskLine(r.name, r.rank, reason, r.amount.map { Decimal($0) }, note:r.place))
                    } else {
                        append(DeskLine(r.name,page.global ? period : r.rank,r.place,r.amount.map { Decimal($0) },note:r.note))
                    }
                }
            }
            return output
        case .agencies:
            let cuts = try filter(month:month,kind:.deduction,query:"")
            let groups = Dictionary(grouping: cuts, by: \.place)
            for name in groups.keys.sorted() {
                try Task.checkCancellation()
                let stats = MonthStats(groups[name] ?? [])
                append(DeskLine(name, String(stats.count), stats.missing == 0 ? "مكتمل" : "مبالغ ناقصة", stats.missing == 0 ? stats.total : nil))
            }
        case .variance:
            func sums(_ label: String) throws -> [String:Decimal] {
                var values = [String:Decimal]()
                for line in try lines(.funding,month:label) {
                    if let amount = line.value { values[line.first, default:0] += amount }
                }
                return values
            }
            let now = try sums(month), before = try sums(compare)
            guard !now.isEmpty, !before.isEmpty, month != compare else { return [] }
            for name in Set(now.keys).union(before.keys).sorted() {
                let a = before[name] ?? 0, b = now[name] ?? 0
                append(DeskLine(name, DeskLine.money(a), DeskLine.money(b), b-a))
            }
        default:
            for line in try lines(page,month:month) { append(line) }
        }
        guard !key.isEmpty else { return output }
        return try output.filter { row in
            try Task.checkCancellation()
            return Self.key([row.first,row.second,row.third,row.last,row.note].joined(separator:" ")).contains(key)
        }
    }
}
