import Foundation
import SwiftData

nonisolated struct TransferLetterPeriod: Sendable {
    let name: String
    let year: Int
    let month: Int

    init(_ name: String) throws {
        let key = MonthName.sortKey(name)
        guard key > 0, (1...12).contains(key % 100) else {
            throw NSError(domain: "TransferLetter", code: 1, userInfo: [NSLocalizedDescriptionKey: tr("تعذّر تحديد شهر الكتاب وسنته من اسم الشهر.", "Could not determine the letter month and year.")])
        }
        self.name = name
        year = key / 100
        month = key % 100
    }
    /// يُترك يوم التوقيع فارغاً؛ العدد الثابت يبقى كما في المرجع.
    var signatureDate: String { " / \(month) / \(year)" }
}

/// مصادر مبالغ الكتب الثابتة؛ لا تستبدل أي بيانات محفوظة ولا تُنشئ تحويلات.
nonisolated struct TransferLetterFigures: Codable, Sendable {
    let month: String
    let foodFund: Double
    let foodTax: Double
    let foodCompany: Double
    let healthcare: Double
    let policeFundDonations: Double
    let sports: Double
    let incomeTax: Double
    let socialProtection: Double
    let contractNominalShare: Double?
    let contractRetirement: Double
    /// لا يُعتمد مبلغ الكاش إذا وُجدت رواتب لم تُعرف طريقة دفعها.
    let payrollCash: Double?
    var treasuryTotal: Double { incomeTax + socialProtection }
    var effectiveContractNominalShare: Double? {
        if missingContractNominal > 0 { return contractNominalReviewed ? availableContractNominalShare : nil }
        return contractNominalShare
    }
    var contractOverrideTotal: Double? = nil
    var contractOverrideSnapshot: ContractOverride? = nil
    var contractOverrideStale = false
    var contractTotal: Double? {
        guard !contractOverrideStale, let share = effectiveContractNominalShare else { return nil }
        return contractOverrideTotal ?? (share + contractRetirement)
    }
    var contractAdjustment: Double? { guard let total = contractTotal, let share = effectiveContractNominalShare else { return nil }; return total - share - contractRetirement }
    var missingContractNominal: Int = 0
    /// حصة الاسمي الموجود فقط، ولا تُستخدم إلا بعد تأكيد المستخدم لهذا الكتاب.
    var availableContractNominalShare: Double? = nil
    var needsContractNominalReview: Bool { missingContractNominal > 0 && (contractOverrideTotal == nil || contractOverrideStale) }
    var contractNominalReviewed = false
}

nonisolated enum TransferLetterFigureError: LocalizedError {
    case missingPayroll
    case missingColumns([String])
    case invalidAmount(String)
    case missingContractNominal(Int)
    var errorDescription: String? {
        switch self {
        case .missingPayroll: tr("لا توجد رواتب للشهر المختار.", "No payroll exists for the selected month.")
        case .missingColumns(let columns): tr("تعذّر التأكد من أعمدة الرواتب التالية: \(columns.joined(separator: "، ")). أعد استيراد ملف الرواتب وتحقق من الأعمدة.", "Missing payroll columns: \(columns.joined(separator: ", ")). Reimport and check the payroll file.")
        case .invalidAmount(let name): tr("المبلغ غير صالح في مصدر \(name).", "Invalid amount in \(name).")
        case .missingContractNominal(let count): tr("توجد \(Num.format(count)) عقود بلا راتب اسمي.", "\(count) contracts lack nominal pay.")
        }
    }
}

nonisolated enum TransferLetterFigureRules {
    /// يستخدم التقسيم المحاسبي المعتمد في كشف عقد الإطعام وكشف البنك نفسه.
    static func make(summary: BankStatementSummary, available: Set<String>) throws -> TransferLetterFigures {
        guard summary.payrollCount > 0 else { throw TransferLetterFigureError.missingPayroll }
        var required = ["الرعاية الصحية", "صندوق شهداء الشرطة", "النشاط الرياضي", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال"]
        if summary.contractCount > 0 {
            required.append("التوقيفات التقاعدية")
            if summary.approvedContractTotal == nil || summary.missingContractNominal != summary.contractCount { required.append("الاسمي") }
        }
        let missing = required.filter { !available.contains($0) }
        guard missing.isEmpty else { throw TransferLetterFigureError.missingColumns(missing) }
        func checked(_ name: String, _ value: Double) throws -> Double {
            guard value.isFinite, value >= 0, value.rounded() == value else { throw TransferLetterFigureError.invalidAmount(name) }
            return value
        }
        let food = try checked("شركة عراق الجوال", summary.breakdown["شركة عراق الجوال"] ?? 0)
        let split = FoodContractReport.Split(total: food)
        return try TransferLetterFigures(month: summary.month,
            foodFund: checked("حصة صندوق الشهداء", split.fund),
            foodTax: checked("ضريبة عقد الإطعام", split.tax),
            foodCompany: checked("شركة عراق الجوال", split.company),
            healthcare: checked("الرعاية الصحية", summary.breakdown["الرعاية الصحية"] ?? 0),
            policeFundDonations: checked("صندوق الشهداء", summary.breakdown["صندوق شهداء الشرطة"] ?? 0),
            sports: checked("النشاط الرياضي", summary.breakdown["النشاط الرياضي"] ?? 0),
            incomeTax: checked("الضريبة", summary.breakdown["الضريبة"] ?? 0),
            socialProtection: checked("الحماية الاجتماعية", summary.breakdown["الحماية الاجتماعية"] ?? 0),
            contractNominalShare: summary.missingContractNominal == 0 ? checked("حصة اسمي العقود", summary.contractNominalShare) : nil,
            contractRetirement: checked("توقيفات العقود", summary.contractRetirement),
            payrollCash: available.contains("طريقة الدفع") && summary.unclassifiedCount == 0 && summary.missingNet == 0
                ? checked("الرواتب كاش", summary.cashNet) : nil,
            contractOverrideTotal: summary.approvedContractTotal,
            contractOverrideSnapshot: summary.manualContractOverride,
            contractOverrideStale: summary.contractOverrideStale,
            missingContractNominal: summary.missingContractNominal,
            availableContractNominalShare: checked("حصة اسمي العقود المتوفرة", summary.contractNominalShare),
            contractNominalReviewed: summary.missingContractNominal > 0 && summary.approvedContractTotal != nil)
    }
}

@ModelActor
actor TransferLetterFigureEngine {
    func figures(month: String) async throws -> TransferLetterFigures {
        let summary = try await BankStatementEngine(modelContainer: modelContainer).summary(month: month)
        return try figures(summary: summary)
    }

    func figures(summary: BankStatementSummary) throws -> TransferLetterFigures {
        let available = try validatedColumns(month: summary.month, contractsOnly: false)
        return try TransferLetterFigureRules.make(summary: summary, available: available)
    }

    func validateContractBasis(_ summary: BankStatementSummary) throws {
        let available = try validatedColumns(month: summary.month, contractsOnly: true)
        let required = summary.missingContractNominal == summary.contractCount ? ["التوقيفات التقاعدية"] : ["الاسمي", "التوقيفات التقاعدية"]
        let missing = required.filter { !available.contains($0) }
        guard missing.isEmpty else { throw TransferLetterFigureError.missingColumns(missing) }
    }

    private func validatedColumns(month: String, contractsOnly: Bool) throws -> Set<String> {
        var descriptor = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
        descriptor.propertiesToFetch = [\.rank, \.rawColumnsData, \.detailsData, \.itemsData]
        let sources: [(String, [String])] = [
            ("الرعاية الصحية", ["الرعاية الصحية", "رعاية صحية"]),
            ("صندوق شهداء الشرطة", ["صندوق الشهداء", "صندوق شهداء الشرطة"]),
            ("النشاط الرياضي", ["نشاط رياضي", "النشاط الرياضي"]),
            ("الضريبة", ["الضريبة", "ضريبة"]),
            ("الحماية الاجتماعية", ["حماية الاجتماعية", "الحماية الاجتماعية"]),
            ("الاسمي", ["الاسمي"]),
            ("التوقيفات التقاعدية", ["توقيفات تقاعدية", "التوقيفات التقاعدية"])
        ]
        let relevant = contractsOnly ? sources.filter { $0.0 == "الاسمي" || $0.0 == "التوقيفات التقاعدية" } : sources
        let matching = relevant.map { ($0.0, Set($0.1.map(ArabicText.normalize))) }
        let mobileKey = ArabicText.normalize("الجوال")
        let paymentKey = ArabicText.normalize("طريقة الدفع")
        let contractRank = ArabicText.normalize("عقود")
        var labels: [String: String] = [:]
        var available: Set<String> = []
        func amountLabel(_ header: String) -> String? {
            if let cached = labels[header] { return cached.isEmpty ? nil : cached }
            let key = ArabicText.normalize(header)
            let label = matching.first { $0.1.contains(key) }?.0 ?? (!contractsOnly && key.contains(mobileKey) ? "شركة عراق الجوال" : nil)
            labels[header] = label ?? ""
            if let label { available.insert(label) }
            if !contractsOnly && key == paymentKey { available.insert("طريقة الدفع") }
            return label
        }
        try modelContext.enumerate(descriptor, batchSize: 256) { employee in
            try Task.checkCancellation()
            if contractsOnly && ArabicText.normalize(employee.rank) != contractRank { return }
            if let raw = employee.rawColumns {
                for i in raw.headers.indices {
                    guard let label = amountLabel(raw.headers[i]) else { continue }
                    let value = raw.values[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { continue }
                    guard let amount = AnnualDeductionAmount.parse(value), amount.rounded() == amount else {
                        throw TransferLetterFigureError.invalidAmount(label)
                    }
                }
            }
            for (header, rawValue) in employee.details {
                guard let label = amountLabel(header) else { continue }
                let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { continue }
                guard let amount = AnnualDeductionAmount.parse(value), amount.rounded() == amount else {
                    throw TransferLetterFigureError.invalidAmount(label)
                }
            }
            for (header, amount) in employee.items {
                guard let label = amountLabel(header) else { continue }
                guard amount.isFinite, amount >= 0, amount.rounded() == amount else {
                    throw TransferLetterFigureError.invalidAmount(label)
                }
            }
        }
        return available
    }
}

nonisolated struct TransferCashEmployee: Sendable, Identifiable {
    let id: Int
    let name: String
    let rank: String
    let workplace: String
    let amount: Double
    /// nil يعني أن لقطة أعمدة الملف غير متاحة؛ النص الفارغ يعني خلية ملاحظات فارغة.
    var caseStatus: String? = nil
}

nonisolated struct TransferCashList: Sendable {
    let month: String
    let employees: [TransferCashEmployee]
    var total: Double { employees.reduce(0) { $0 + $1.amount } }
    var repeatedNameRows: Int { max(0, employees.count - Set(employees.map { ArabicText.matchKey($0.name) }).count) }
}

@ModelActor
actor TransferCashListEngine {
    /// يُرفض الكشف إن تعذّر تصنيف أي راتب، لأن ذلك قد يُسقط موظفاً يستحق الصرف كاش.
    nonisolated static func caseStatus(_ raw: PayrollColumnSnapshot?) -> String? {
        var status: String?
        if let raw {
            let names = ["صافي الراتب", "الراتب الصافي", "الصافي", "صافي", "net salary", "net"].map(ArabicText.normalize)
            let indices = raw.headers.indices.filter { names.contains(ArabicText.normalize(raw.headers[$0])) }
            if indices.count == 1, let netIndex = indices.first, netIndex + 1 < raw.headers.count {
                let header = ArabicText.normalize(raw.headers[netIndex + 1])
                if header.hasPrefix(ArabicText.normalize("الملاحظات")) || header.hasPrefix(ArabicText.normalize("ملاحظات")) || header == ArabicText.normalize("ملاحظة") {
                    status = raw.values[netIndex + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return status
    }
    func list(month: String) throws -> TransferCashList {
        var descriptor = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
        descriptor.propertiesToFetch = [\.name, \.rank, \.workplace, \.netSalary, \.detailsData, \.rawColumnsData]
        let employees = try modelContext.fetch(descriptor)
        guard !employees.isEmpty else { throw TransferLetterFigureError.missingPayroll }
        var result: [TransferCashEmployee] = []
        for (index, employee) in employees.enumerated() {
            if index.isMultiple(of: 512) { try Task.checkCancellation() }
            guard let net = employee.netSalary, net.isFinite, net >= 0, net.rounded() == net else {
                throw TransferLetterFigureError.invalidAmount(tr("صافي الراتب", "net pay"))
            }
            if net == 0 { continue }
            let payment = ArabicText.normalize(employee.details["طريقة الدفع"] ?? "")
            let cash = payment.contains("كاش") || payment.contains("نقد")
            let card = payment.contains("بطاق") || payment.contains("كارت") || payment.contains("ماستر")
            guard cash != card else {
                throw NSError(domain: "TransferCash", code: 1, userInfo: [NSLocalizedDescriptionKey: tr("توجد رواتب بلا طريقة دفع واضحة؛ تحقق منها قبل إنشاء قائمة الكاش.", "Some payroll rows have an unclear payment method; review them before creating the cash list.")])
            }
            if cash {
                let status = Self.caseStatus(employee.rawColumns)
                result.append(TransferCashEmployee(id: index, name: employee.name, rank: employee.rank, workplace: employee.workplace, amount: net, caseStatus: status))
            }
        }
        result.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return TransferCashList(month: month, employees: result)
    }
}
