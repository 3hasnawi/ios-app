import Foundation

func tr(_ arabic: String, _ english: String) -> String { arabic }
enum Num { static func format(_ value: Int) -> String { String(value) } }
enum MonthName { static func sortKey(_ month: String) -> Int { 202611 } }
struct CustomTransferTemplate: Codable, Equatable { var header = "" }

var headings = TransferLetterCustomizationStore()
headings.common.letterTemplate = CustomTransferTemplate(header: CustomTransferTemplate.legacyHeading)
precondition(headings.effective(for: "sample").letterTemplate?.header == CustomTransferTemplate.standardHeading)
headings.common.letterTemplate?.header = "ترويسة تجريبية"
precondition(headings.effective(for: "sample").letterTemplate?.header == "ترويسة تجريبية")

// These cases use explicit links and have no Word reference pack.
enum TransferWordReferenceAccounts {
    static func individualBeneficiary(bookID: String, references: Data, payerIBAN: String) throws -> String? { nil }
}

let month = "تشرين الثاني 2026"
var bank = BankStatementSummary(month: month)
bank.payrollCount = 2
bank.bankDeductions = 100
bank.executionDeductions = 100
bank.executionCount = 2
bank.cashNet = 120
bank.cardNet = 800
let manual = BankManualAmounts(accumulatedLeave: 10, employeeRewards: 20, singleList: 30)
let figures = try TransferLetterFigureRules.make(summary: bank, available: ["الرعاية الصحية", "صندوق شهداء الشرطة", "النشاط الرياضي", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال", "طريقة الدفع"])
var contractBank = bank
contractBank.contractCount = 2
contractBank.contractNominal = 1000
contractBank.contractRetirement = 20
contractBank.missingContractNominal = 1
let columns: Set<String> = ["الرعاية الصحية", "صندوق شهداء الشرطة", "النشاط الرياضي", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال", "الاسمي", "التوقيفات التقاعدية"]
var contractFigures = try TransferLetterFigureRules.make(summary: contractBank, available: columns)
contractFigures.contractNominalReviewed = true
precondition(contractBank.unreviewedContractNominal == 1 && contractFigures.needsContractNominalReview)
contractBank.manualContractOverride = ContractOverride(total: 0, nominal: 1000, retirement: 20, count: 2, missing: 1)
contractFigures = try TransferLetterFigureRules.make(summary: contractBank, available: columns)
precondition(contractBank.unreviewedContractNominal == 0 && contractBank.missingContractNominal == 1)
precondition(!contractFigures.needsContractNominalReview && contractFigures.contractTotal == 0)
contractBank.contractRetirement += 1
contractFigures = try TransferLetterFigureRules.make(summary: contractBank, available: columns)
precondition(contractBank.unreviewedContractNominal == 1 && contractFigures.needsContractNominalReview && contractFigures.contractTotal == nil)
func entity(_ title: String, _ account: String) -> TransferEntity {
    TransferEntity(group: ReportGroup(kind: .deductions, month: month, title: title, count: 2, total: 50, byEntity: false),
        account: SavedExecutionAccount(entity: title, iban: "", branch: "الرافدين / فرع الأنبار", swift: "", localAccount: account),
        category: .anbar, missingAmounts: 0)
}
let a = entity("جهة تجريبية أ", "000000000000031")
let b = entity("جهة تجريبية ب", "000000000000032")
let revision = TransferDraftRevision(sourceKey: month, accounts: Data(), categories: Data(), payrollLinks: Data(), customization: Data(),
                                     references: Data(), payerName: "", payerIBAN: "")
var links = ["housing": TransferLetterEntityLinks.Link(a), "water": TransferLetterEntityLinks.Link(b)]
func match(_ batch: ContractTransferBatch? = nil, stale: Bool = false) throws -> TransferBookCoverage {
    let routes = try TransferBookCoverage.individualBooks([a, b], revision: revision, saved: JSONEncoder().encode(links))
    return TransferBookCoverage.calculate(bank: bank, figures: figures, entities: [a, b], batch: batch, individual: routes, stale: stale)
}
let all = try match()
precondition(all.complete && all.covered == 220 && all.required == bank.bankTotal + manual.total - 800 - 10 - 20 - 30)
precondition(all.rows.first { $0.id == "cash" }?.current == 120)
precondition(all.groupTotals[.anbar] == 220 && all.groupTotals[.otherBanks] == 0)
let treasury = TransferBookCoverage.calculate(bank: bank, figures: figures, entities: [a, b], batch: nil,
    individual: [a.id: ["أ"], b.id: ["ب"]], stale: false, treasury: ["treasury_schools": ["بند أ": 20, "بند ب": 30]])
precondition(treasury.required == 220 && treasury.covered == 270 && treasury.groupTotals[.anbar] == 270 && treasury.excess == 50)
links.removeValue(forKey: "water")
let missing = try match()
precondition(!missing.complete && missing.missing == 50 && missing.groupTotals[.anbar] == 220)
links["water"] = TransferLetterEntityLinks.Link(a)
let offset = try match()
precondition(!offset.complete && offset.covered == offset.required && offset.missing == 50 && offset.excess == 50)
precondition(all.discrepancy == nil && missing.discrepancy != nil)
precondition(offset.discrepancy?.rows.count == 2 && missing.discrepancy != offset.discrepancy)
let unchanged = try match()
precondition(unchanged.discrepancy == offset.discrepancy)
var moved = offset
if let index = moved.rows.firstIndex(where: { $0.difference != 0 }) {
    moved.rows[index].books.append("كتاب تجريبي جديد")
}
precondition(moved.covered == offset.covered && moved.discrepancy != offset.discrepancy)
precondition(offset.rows.filter { $0.needsReview }.count == 2)
func part(_ entity: TransferEntity, _ n: Int) -> ContractTransferPart {
    func row(_ id: Int, _ value: Double) -> ReportRow {
        ReportRow(id: id, name: "اسم تجريبي", rank: "رتبة", workplace: "", amount: value, note: "", entity: entity.group.title)
    }
    return ContractTransferPart(entity: entity, current: [row(n, 30)], deferred: [row(n + 1, 20)])
}
let batch = ContractTransferBatch(id: UUID(), month: month, importedAt: .now, created: .now, figures: figures, payer: "", iban: "", links: Data(), parts: [part(a, 1), part(b, 3)])
let split = try match(batch)
precondition(split.complete && split.rows.first { $0.title == a.group.title }?.current == 30 && split.rows.first { $0.title == a.group.title }?.deferred == 20)
let stale = try match(batch, stale: true)
precondition(!stale.complete)
print("Passed cash and exclusions, explicit links, missing and duplicate with zero net difference, split and stale revision")

let original = SavedExecutionAccount(entity: "جهة اختبار ألف", iban: "IQ45TEST023000000000031", branch: "فرع تجريبي", swift: "TESTIQBA023")
let secondIBAN = "IQ18TEST023000000000032"
let suggestion = BeneficiaryDirectory.recognize(secondIBAN, accounts: [original])
precondition(suggestion?.name == original.branch && suggestion?.swift == original.swift)
precondition(BeneficiaryDirectory.recognize("IQ26TEST024000000000032", accounts: [original]) == nil)
precondition(BeneficiaryDirectory.recognize(String(secondIBAN.dropLast()) + "9", accounts: [original]) == nil)
let conflict = SavedExecutionAccount(entity: "جهة جيم", iban: original.iban, branch: "فرع آخر", swift: original.swift)
precondition(BeneficiaryDirectory.recognize(secondIBAN, accounts: [original, conflict]) == nil)
var second = SavedExecutionAccount(entity: "جهة اختبار باء", iban: secondIBAN, branch: original.branch, swift: original.swift)
let added = try BeneficiaryDirectory.adding(second, to: [original])
let restored = try JSONDecoder().decode([SavedExecutionAccount].self, from: JSONEncoder().encode(added))
precondition(restored.count == 2 && restored[1].iban == secondIBAN && restored[1].swift == original.swift)
precondition((try? BeneficiaryDirectory.adding(second, to: restored)) == nil)
second.localAccount = "023000000000099"
precondition((try? BeneficiaryDirectory.adding(second, to: [original])) == nil)
print("Passed beneficiary entry, backup fields, branch recognition, conflicts and local account checks")

// Independent monthly sources survive a settings round trip and offsetting differences remain visible.
func taxRow(_ period: Int, _ gross: Decimal) -> MobileTaxMonth {
    MobileTaxMonth(period: period, gross: gross, fund: 0, bank: gross, tax: 0, fiscal: 0, judicial: 0, company: gross)
}
let historic = taxRow(202611, 85)
let stamped = MonthlyTransferApproval(id: UUID(), period: 202612, month: "شهر تجريبي", approvedAt: 1,
    required: offset.required, rows: offset.rows, warnings: [], payer: "دافع تجريبي", payerAccount: "",
    entries: [], tax: taxRow(202612, 100), files: [.init(title: "وهمي", ext: "csv", data: Data([1,2,3]))])
let restoredApprovals = try MonthlyTransferApproval.read(JSONEncoder().encode([stamped]))
precondition(restoredApprovals[0].report.discrepancy == offset.discrepancy && restoredApprovals[0].files[0].data == Data([1,2,3]))
var cancelled = stamped
cancelled.cancelledAt = 2
let suspended = MonthlyTransferApproval.taxRegister(history: [cancelled], saved: [historic, taxRow(202612, 250)])
precondition(suspended.rows.map(\.period) == [202611] && suspended.pending == [stamped.month])
let renewed = MonthlyTransferApproval(id: UUID(), period: 202612, month: stamped.month, approvedAt: 3,
    required: 200, rows: [], warnings: [], payer: stamped.payer, payerAccount: "", entries: [], tax: taxRow(202612, 150), files: [])
let replaced = MonthlyTransferApproval.taxRegister(history: [cancelled, renewed], saved: [historic, taxRow(202612, 250)])
precondition(replaced.rows.map(\.gross) == [85, 150] && replaced.pending.isEmpty)
do {
    _ = try MonthlyTransferApproval.read(JSONEncoder().encode([stamped, renewed]))
    fatalError("Accepted two active approvals for one month")
} catch {}
print("Monthly approval freeze, cancellation, tax replacement and offsetting differences passed")
