import Foundation
import PDFKit
import AppKit
func iban(_ code: String, _ serial: Int) -> String {
    let bban = code + String(format: "%015d", serial)
    var mod = 0
    for c in (bban + "IQ00").utf8 {
        for d in (c >= 65 ? String(c - 55) : String(c - 48)).utf8 { mod = (mod * 10 + Int(d - 48)) % 97 }
    }
    return "IQ" + String(format: "%02d", 98 - mod) + bban
}
func entry(_ code: String, _ serial: Int, _ amount: String, bic: String? = nil) -> EmployeeRefund.Entry {
    .init(person: .init(name: "منتسب تجريبي " + String(serial), rank: "", workplace: "", iban: iban(code, serial), bank: code,
        payrollBIC: .value(bic ?? code + "IQ00" + String(format: "%03d", serial))), amount: amount)
}
let payer = iban("RAFB", 99)
let entries = [entry("RAFB", 1, "١٠٬٠٠٠"), entry("RSHD", 2, "4,000"), entry("OTHR", 3, "2500"), entry("RSHD", 4, "500")]
let banks = Dictionary(uniqueKeysWithValues: ["RAFB","RSHD","OTHR"].map { ($0, RefundBank(name: $0, bic: $0 + "IQ00")) })
func plan(_ rows: [EmployeeRefund.Entry], _ directory: [String: RefundBank] = banks) throws -> EmployeeRefund.Batch {
    try EmployeeRefund.plan(entries: rows, banks: directory, payer: "جهة اختبار", account: payer, source: "مصدر تجريبي")
}
// Exercise every built-in template through the same archive and substitution used by the editor.
let bookIDs = ["rafidain_group","other_banks_group","food_company","food_tax","tax_social","cash_salary","contracts",
               "ramadi","housing","water","rafidain_anbar","treasury_guarantee","treasury_schools"]
var catalog = TransferLetterCustomizationStore()
for id in bookIDs {
    var template = RefundLetterSettings().editorTemplate
    template.title = id
    template.firstSigner = "اسم تجريبي"
    template.body = "يرجى الاطلاع\u{2028}" + TransferLetterBody.template(for: id)!
    catalog.individual[id] = TransferLetterCustomization(manualCommittee: true, letterTemplate: template)
}
var reloaded = try JSONDecoder().decode(TransferLetterCustomizationStore.self, from: JSONEncoder().encode(catalog))
try reloaded.validateUnifiedTemplates()
for id in bookIDs {
    let original = catalog.individual[id]!.letterTemplate!
    let savedForm = reloaded.effective(for: id).letterTemplate!
    precondition(savedForm.firstSigner.isEmpty && original.firstSigner == "اسم تجريبي")
    reloaded.saveTemplate(original, original: original, changes: .init(), for: id)
    precondition(reloaded.individual[id]?.manualCommittee == false)
    precondition(reloaded.individual[id]?.letterTemplate?.firstSigner == "")
    let values = Dictionary(uniqueKeysWithValues: TransferLetterBody.fieldNames(for: id).map { ($0, "تجربة") })
    let text = try TransferLetterBody.render(id: id, custom: savedForm.body, values: values)
    precondition(text.hasPrefix("يرجى الاطلاع\u{2028}") && !text.contains("{{"))
}
try reloaded.validateUnifiedTemplates()
reloaded.bankCommittee = .init(first: "مدير\r\nأول\r\nاللجنة", second: "عضو", third: "ثالث")
let snapshot = try JSONDecoder().decode(TransferLetterCustomizationStore.self, from: reloaded.encoded(over: JSONEncoder().encode(catalog)))
for id in bookIDs {
    let template = snapshot.effective(for: id).letterTemplate!
    precondition([template.firstSigner, template.secondSigner, template.thirdSigner] == ["مدير\nأول\nاللجنة","عضو","ثالث"])
}
print("PASS all built-in letter templates saved, reloaded and rendered with manual breaks")
var headings = TransferLetterCustomizationStore()
var legacyForm = CustomTransferTemplate()
legacyForm.header = CustomTransferTemplate.legacyHeading
for id in ["rafidain_group", "other_banks_group"] {
    headings.individual[id] = TransferLetterCustomization(letterTemplate: legacyForm)
    precondition(headings.effective(for: id).letterTemplate?.header == CustomTransferTemplate.standardHeading)
}
precondition(headings.customHeading(legacyForm).header == CustomTransferTemplate.standardHeading)
legacyForm.header = "ترويسة مخصصة"
precondition(headings.customHeading(legacyForm).header == legacyForm.header)
print("PASS group and custom headings")
let batch = try plan(entries)
precondition(batch.total == 17000 && batch.groups.count == 3)
let other = batch.groups.filter { !$0.isRafidain }
let blocks = try EmployeeRefundExport.letter(other, batch: batch, letters: .init(), date: "1 / 1 / 2026")
guard case .table(let table) = blocks[5] else { fatalError() }
precondition(table.headers == ["ت","اسم المصرف","المبلغ","عدد المنتسبين","Receiver BIC"])
precondition(table.rows.map({ $0.map(ArabicText.latinDigits) }) == [["1","OTHR","2,500","1","OTHRIQ00003"], ["2","RSHD","4,500","2","RSHDIQ00002"], ["","المجموع","7,000","3",""]])
guard case .paragraph(let otherBody) = blocks[4] else { fatalError() }
var editedRefund = RefundLetterSettings()
var editedForm = editedRefund.editorTemplate
editedForm.body = "للتجربة\u{2028}" + editedForm.body
editedForm.firstSigner = "تعديل غير مسموح"
try editedRefund.applyEditor(editedForm)
precondition(editedRefund.first.isEmpty && editedRefund.template?.firstSigner == "")
let decodedRefund = try JSONDecoder().decode(RefundLetterSettings.self, from: JSONEncoder().encode(editedRefund))
let changedLetter = try EmployeeRefundExport.letter(other, batch: batch, letters: decodedRefund, date: " / ١١ / ٢٠٢٦")
guard case .paragraph(let changedBody) = changedLetter[4] else { fatalError() }
precondition(changedBody.text == "للتجربة\u{2028}" + otherBody.text)
for bad in ["{{المبلغ}}", "{{الوجهة}}", "{{العدد}}", "{{الحساب}}", "{{كتابة}}", "{{المصدر}}"] {
    var invalid = editedForm
    invalid.body = invalid.body.replacingOccurrences(of: bad, with: "")
    precondition((try? editedRefund.applyEditor(invalid)) == nil)
}
let otherWords = try ArabicAmountWords.dinars(7000)
precondition(otherBody.text.contains(otherWords) && otherBody.text.contains("عددهم (٣)") && otherBody.text.contains("مصدر تجريبي"))
precondition(otherBody.text.contains("إلى حسابات المصارف المبينة في الجدول أدناه"))
// قد تتضمن الدفعة الرافدين أيضاً؛ صياغة الكتاب الثاني تعتمد مصارف ذلك الكتاب وحده.
let mixed = try plan([entries[0], entries[1], entries[3]], ["RSHD": RefundBank(name: "مصرف تجريبي", bic: "RSHDIQ00")])
let singleBank = mixed.groups.filter { !$0.isRafidain }
let singleBlocks = try EmployeeRefundExport.letter(singleBank, batch: mixed, letters: .init(), date: "1 / 1 / 2026")
guard case .paragraph(let singleBody) = singleBlocks[4], case .table(let singleTable) = singleBlocks[5] else { fatalError() }
precondition(singleBody.text.contains("إلى حساب مصرف تجريبي، رمز السويفت (RSHDIQ00002)"))
precondition(singleBody.text.contains("ملف CSV المرفق") && singleBody.text.contains("عددهم (٢)"))
precondition(singleTable.rows.map({ $0.map(ArabicText.latinDigits) }) == [["1","مصرف تجريبي","4,500","2","RSHDIQ00002"]])
let bankCSV = EmployeeRefund.csv(singleBank[0], batch: mixed, day: "20260101")
let bankRows = String(decoding: bankCSV, as: UTF8.self).components(separatedBy: "\r\n").dropFirst().map { $0.components(separatedBy: "|") }
precondition(bankRows.count == 2 && bankRows[0][6] == "RSHDIQ00002" && bankRows[1][6] == "RSHDIQ00004")
precondition(bankRows[0][8] == iban("RSHD", 2) && bankRows[1][8] == iban("RSHD", 4))
let raf = try plan([entries[0]], [:])
let rafBlocks = try EmployeeRefundExport.letter(raf.groups, batch: raf, letters: .init(), date: "1 / 1 / 2026")
guard case .paragraph(let rafBody) = rafBlocks[4], case .paragraph(let attachment) = rafBlocks[5] else { fatalError() }
precondition(rafBody.text.contains("مصرف الرافدين / فرع المستنصر المرقم (RAFBIQB1098)") && rafBody.text.contains("عددهم (١)"))
precondition(attachment.text.contains("قرص CD"))
precondition(EmployeeRefund.csv(raf.groups[0], batch: raf, day: "20260101").range(of: Data("|RAFBIQ00001|".utf8)) != nil)
var refs = Set<String>(), csvSum: Int64 = 0, offset = 0
var expectedAmounts = [iban("RAFB", 1): "10000", iban("RSHD", 2): "4000", iban("OTHR", 3): "2500", iban("RSHD", 4): "500"]
for group in batch.groups {
    let csv = EmployeeRefund.csv(group, batch: batch, day: "20260101")
    for line in String(decoding: csv, as: UTF8.self).components(separatedBy: "\r\n").dropFirst() {
        let fields = line.components(separatedBy: "|")
        precondition(fields.count == 11 && refs.insert(fields[0]).inserted && entries.contains { $0.person.iban == fields[8] && $0.person.payrollBIC == .value(fields[6]) })
        precondition(EmployeeRefund.bankCode(fields[8]) == group.code && fields[9] == "اعادة مبالغ تنفيذ" && fields[10] == "SLEV")
        precondition(expectedAmounts.removeValue(forKey: fields[8]) == fields[4])
        csvSum += Int64(fields[4])!
    }
    offset += group.payments.count
}
precondition(expectedAmounts.isEmpty && csvSum == batch.total && offset == 4)
precondition((try? plan([entries[0], entry("RSHD", 2, "")])) == nil)
let refundSheet = EmployeeRefundExport.roster(batch, date: "2026/01/01")
precondition(refundSheet.auditLayout && refundSheet.refundBankCount == 3 && !refundSheet.landscape)
let workplaceSheet = EmployeeRefundExport.roster(batch, date: "2026/01/01", workplace: true)
precondition(workplaceSheet.columns.last?.title == "محل العمل" && refundSheet.columns.last?.title == "المصرف")
precondition(workplaceSheet.rows.prefix(3) == refundSheet.rows.prefix(3) && workplaceSheet.amounts == refundSheet.amounts)
precondition(workplaceSheet.rows.dropFirst(4).allSatisfy { $0.last == "—" })
precondition(refundSheet.rows.count == 8 && refundSheet.total == Double(batch.total))
precondition(refundSheet.rows[3][1] == "اسم المنتسب" && refundSheet.serialNumber(4) == 1)
precondition(refundSheet.rows.prefix(3).compactMap { Int($0[3]) }.reduce(0,+) == 4)
for (sample, count) in [(entries, 7), ([entries[0]], 4), ([entries[1],entries[3]], 4)] {
    let urls = try EmployeeRefundExport.make(try plan(sample), date: Date(), letters: .init())
    precondition(urls.count == count && Set(urls.map(\.lastPathComponent)).count == count)
    try FileManager.default.removeItem(at: urls[0].deletingLastPathComponent())
}
for (choice, ext) in [(EmployeeRefundExport.Output.letter(rafidain: true), "pdf"), (.letter(rafidain: false), "pdf"), (.roster, "pdf"), (.csv("RSHD"), "csv")] {
    let files = try EmployeeRefundExport.make(batch, date: Date(), letters: .init(), only: choice)
    precondition(files.count == 1 && files[0].pathExtension == ext)
    try FileManager.default.removeItem(at: files[0].deletingLastPathComponent())
}
precondition((try? plan(entries + [entries[0]])) == nil && (try? plan([])) == nil)
var wrong = banks; wrong["RSHD"]?.bic = "OTHRIQ00"
precondition(batch.groups.first { $0.isRafidain }?.bank.bic == "RAFBIQB1098")
let outdated = try plan(entries, wrong)
precondition(outdated.groups.first { $0.code == "RSHD" }?.bank.bic == "RSHDIQ00002")
precondition((try? plan(entries, [:])) == nil)
var preferred = banks
preferred["RSHD"]?.bic = "RSHDIQ00004"
let tied = try plan(entries.reversed(), preferred)
precondition(tied.groups.first { $0.code == "RSHD" }?.bank.bic == "RSHDIQ00004")
let majority = try plan(entries + [entry("RSHD", 5, "1", bic: "RSHDIQ00002"),
                                   entry("OTHR", 6, "1", bic: "OTHRIQ00009"),
                                   entry("OTHR", 7, "1", bic: "OTHRIQ00009")], preferred)
let majorityGroups = majority.groups.filter { !$0.isRafidain }
let majorityBlocks = try EmployeeRefundExport.letter(majorityGroups, batch: majority, letters: .init(), date: "1 / 1 / 2026")
guard case .table(let majorityTable) = majorityBlocks[5] else { fatalError() }
precondition(majorityTable.rows.map({ $0.map(ArabicText.latinDigits) }) == [["1","OTHR","2,502","3","OTHRIQ00009"], ["2","RSHD","4,501","3","RSHDIQ00002"], ["","المجموع","7,003","6",""]])
let sole = try plan([entries[1]], ["RSHD": RefundBank(name: "مصرف تجريبي")])
precondition(sole.groups.first?.bank.bic == "RSHDIQ00002")
precondition((try? plan([entry("RAFB", 99, "100")])) == nil && EmployeeRefund.bankCode("IQ00RAFB1234") == nil)
for invalid in ["0","-1","1.5","123,45","9999999999999999","nan"] { precondition(EmployeeRefund.amount(invalid) == nil) }
precondition((try? plan([entry("RAFB", 1, "999999999999999"), entry("RAFB", 2, "1")])) == nil)
print("Refund bank routing, CSVs, letter table totals, single/mixed batches and rejected transfers passed.")

let standalone = try plan([entries[3]])
let singleCSV = EmployeeRefund.csv(standalone.groups[0], batch: standalone, day: "20260101")
let singleRef = String(decoding: singleCSV, as: UTF8.self).components(separatedBy: "\r\n")[1].components(separatedBy: "|")[0]
precondition(refs.contains(singleRef) && singleRef.count <= 35)
let changed = try plan([entry("RSHD", 4, "501")])
precondition(EmployeeRefund.csv(changed.groups[0], batch: changed, day: "20260101") != singleCSV)

// تُستخدم خلايا الرواتب المحفوظة في اللقطة حتى لو سبق الاستيراد هذه الميزة.
let raw = PayrollColumnSnapshot.decode(PayrollColumnSnapshot.encode(headers: ["IBAN","رمز السويفت","Receiver BIC"], values: ["ignored"," rshdiq00002 ","RSHDIQ٠٠٠٠٢"]))
precondition(EmployeeRefund.payrollBIC(details: [:], columns: raw) == .value("RSHDIQ00002"))
precondition(EmployeeRefund.payrollBIC(details: ["Swift_Code":"rshdiq00"], columns: nil) == .value("RSHDIQ00"))
precondition(EmployeeRefund.payrollBIC(details: ["BIC":"RSHDIQ00004"], columns: raw) == .conflicting)
precondition(EmployeeRefund.payrollBIC(details: ["رمز الفرع":"002"], columns: nil) == .missingColumn)
for bad in ["", "RSHDIQ0", "OTHRIQ00002"] {
    precondition((try? plan([entry("RSHD", 2, "100", bic: bad)])) == nil)
}
let twoRaf = try plan([entries[0], entry("RAFB", 7, "100")], [:])
let rafCSV = String(decoding: EmployeeRefund.csv(twoRaf.groups[0], batch: twoRaf, day: "20260101"), as: UTF8.self)
precondition(twoRaf.groups.count == 1 && rafCSV.contains("|RAFBIQ00001|") && rafCSV.contains("|RAFBIQ00007|"))
precondition(!rafCSV.contains("|RAFBIQB1098|"))

precondition(EmployeeRefund.payrollBIC(details: ["SWIFT":"  "], columns: nil) == .empty)
precondition(EmployeeRefund.payrollBIC(details: ["SWIFT":"\u{200f}RAFBiq00\u{200e}"], columns: nil) == .value("RAFBIQ00"))

let historical = PayrollColumnSnapshot(headers: ["الرفرنس"], values: ["RAFBIQ00007"])
precondition(EmployeeRefund.payrollBIC(details: [:], columns: historical) == .value("RAFBIQ00007"))
precondition(EmployeeRefund.payrollBIC(details: ["الرفرنس":"RAFBIQ00007"], columns: nil) == .value("RAFBIQ00007"))
precondition(EmployeeRefund.payrollBIC(details: ["Receiver BIC":"RAFBIQ00008"], columns: historical) == .conflicting)
precondition(EmployeeRefund.payrollBIC(details: ["الرفرنس":"٠"], columns: nil) == .empty)
precondition(EmployeeRefund.payrollBIC(details: ["الرفرنس":"0", "Receiver BIC":"RAFBIQ00008"], columns: nil) == .value("RAFBIQ00008"))

// يوم مميز للتحقق من بقائه في CSV وترك خانته للكتابة اليدوية في الكتاب.
let refundDay = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 12))!
var signers = RefundLetterSettings()
let elongatedName = "حــــامد تجريبي"
signers.first = elongatedName
signers.second = "العضو الثاني"
signers.third = "العضو الثالث"
// قد تحمل الدفعة المؤرشفة فقرة نسخ مختلفة في كل كتاب، أو في القالب الموروث.
func legacySettings(_ footer: String, number: String) throws -> RefundLetterSettings {
    var settings = signers
    settings.header = "جمهورية العراق\nوزارة الداخلية\nقيادة شرطة محافظة الأنبار\nقسم الحسابات"
    precondition(settings.editorTemplate.header == CustomTransferTemplate.standardHeading)
    var template = CustomTransferTemplate()
    template.number = "٩٩"
    template.footer = "وجهة أخرى من قالب التحويلات"
    settings.template = template
    var record = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
    record["number"] = number
    record["footer"] = footer
    return try JSONDecoder().decode(RefundLetterSettings.self, from: JSONSerialization.data(withJSONObject: record))
}
let letters = try RefundLetters(rafidain: legacySettings("الأرشيف.", number: ""), otherBanks: legacySettings("جهة قديمة", number: "٧٧"))
let issuedAt = ISO8601DateFormatter().date(from: "2026-11-30T21:05:00Z")!
let december = try LetterIssueDates(template: nil, issuedAt: issuedAt)
let bodyMonth = try TransferLetterCustomValues.bodyMonth(nil, source: "تشرين الثاني 2026")
precondition(december.outgoing == " / ١٢ / ٢٠٢٦" && december.committee == december.outgoing && MonthName.sortKey(bodyMonth) == 202611)
var overrides = CustomTransferTemplate()
overrides.outgoingDate = "2/12/2026"; overrides.committeeDate = "3/1/2027"
let printed = try LetterIssueDates(template: overrides, issuedAt: issuedAt)
precondition(printed.outgoing == "٢ / ١٢ / ٢٠٢٦" && printed.committee == "٣ / ١ / ٢٠٢٧")
let expectedCopies = "نسخة منه إلى\nشعبة المصروفات / شعبة الموازنة / شعبة الرواتب / إجراء اللازم والمتابعة."
for (groups, settings) in [(raf.groups, letters.rafidain), (other, letters.otherBanks)] {
    let letter = try EmployeeRefundExport.letter(groups, batch: batch, letters: settings, date: " / ١١ / ٢٠٢٦")
    guard case .paragraph(let copies) = letter.last else { fatalError("Missing copies footer") }
    guard case .paragraph(let reference) = letter[1] else { fatalError("Missing reference") }
    precondition(reference.text.components(separatedBy: "\n").first == "العدد: ١\u{200F}/٢٢/ح/")
    guard case .table(let committee) = letter[letter.count - 2] else { fatalError("Missing signatures") }
    precondition(committee.rows[0].count == 3 && committee.rows[0].prefix(2).allSatisfy { $0.hasSuffix(" / ١١ / ٢٠٢٦") } && committee.rows[0][2].hasSuffix(" / تشرين الثاني / ٢٠٢٦"))
    precondition(committee.rows[0][0].components(separatedBy: "\n")[1] == elongatedName)
    precondition(copies.text == expectedCopies)
}
let codes = ["RSHD", "OTHR", "BANK", "TEST"]
let directory = Dictionary(uniqueKeysWithValues: codes.map { ($0, RefundBank(name: "مصرف تجريبي للاستثمار والتمويل " + $0)) })
for bankCount in [1, 4] {
    let selectedCodes = codes.prefix(bankCount)
    let sample = [entry("RAFB", 1, "500000")] + selectedCodes.enumerated().map { entry($0.element, $0.offset + 2, "1500000") }
    let urls = try EmployeeRefundExport.make(try plan(sample, directory), date: refundDay, letters: letters, issuedAt: issuedAt)
    defer { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
    let csvURLs = urls.filter { $0.pathExtension == "csv" }
    let recovered = try RefundCSVRecovery.read(csvURLs)
    precondition(recovered.payments.count == sample.count && recovered.payer == "جهة اختبار" && recovered.source.isEmpty)
    let restoredEntries = try recovered.payments.map { payment -> EmployeeRefund.Entry in
        guard let original = sample.first(where: { $0.person.iban == payment.iban }) else { throw CocoaError(.fileReadCorruptFile) }
        return .init(person: original.person, amount: String(payment.amount), recoveredReference: payment.recoveredReference)
    }
    let restored = try EmployeeRefund.plan(entries: restoredEntries, banks: directory, payer: recovered.payer, account: recovered.account, source: recovered.source)
    for group in restored.groups {
        let original = csvURLs.first { $0.lastPathComponent.contains(group.code) }!
        let data = try Data(contentsOf: original)
        precondition(EmployeeRefund.csv(group, batch: restored, day: "20261201") == data)
    }
    let code = restored.groups[0].code
    let nextExport = try EmployeeRefundExport.make(restored, date: refundDay, letters: letters, only: .csv(code), issuedAt: issuedAt.addingTimeInterval(86400))
    defer { try? FileManager.default.removeItem(at: nextExport[0].deletingLastPathComponent()) }
    let oldURL = csvURLs.first { $0.lastPathComponent.hasSuffix(code + ".csv") }!
    let oldRows = try String(contentsOf: oldURL, encoding: .utf8).components(separatedBy: "\r\n").dropFirst()
    let newRows = try String(contentsOf: nextExport[0], encoding: .utf8).components(separatedBy: "\r\n").dropFirst()
    precondition(oldRows.count == newRows.count && !newRows.isEmpty)
    for (old, new) in zip(oldRows, newRows) {
        let a = old.components(separatedBy: "|"), b = new.components(separatedBy: "|")
        precondition(b[1] == "20261202" && b[0].hasPrefix(b[1]) && a[0] != b[0] && a.dropFirst(2) == b.dropFirst(2))
    }
    let legacyURL = urls[0].deletingLastPathComponent().appendingPathComponent("legacy.csv")
    let currentText = try String(contentsOf: csvURLs[0], encoding: .utf8)
    for source in ["", "مصدر تجريبي"] {
        let oldReason = source.isEmpty ? "إعادة مبالغ زائدة في التسديد" : "إعادة مبالغ زائدة في التسديد - " + source
        try currentText.replacingOccurrences(of: "|اعادة مبالغ تنفيذ|", with: "|" + oldReason + "|").write(to: legacyURL, atomically: true, encoding: .utf8)
        let old = try RefundCSVRecovery.read([legacyURL])
        precondition(old.source == source && !old.payments.isEmpty)
    }
    precondition((try? RefundCSVRecovery.read(csvURLs + [csvURLs[0]])) == nil)
    for url in urls {
        if url.pathExtension == "csv" {
            let csv = try String(contentsOf: url, encoding: .utf8)
            precondition(csv.contains("|20261201|"))
            continue
        }
        if url.pathExtension == "xlsx" {
            let xml = try String(contentsOf: url, encoding: .utf8)
            precondition(xml.contains("ملخص المصارف") && xml.contains("اسم المنتسب"))
            let firstDetail = bankCount + 1 + 6
            precondition(xml.contains("SUM(C\(firstDetail):C\(firstDetail+sample.count-1))"))
            for entry in sample { precondition(xml.contains(entry.person.iban)) }
            continue
        }
        let pdf = PDFDocument(url: url)!
        precondition(pdf.pageCount == 1)
        let page = pdf.page(at: 0)!
        let text = ArabicText.latinDigits(page.string ?? "")
        if url.lastPathComponent.hasPrefix("قائمة") {
            for entry in sample { precondition(text.contains(entry.person.iban)) }
            continue
        }
        let plain = text.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: "ـ", with: "").filter { !$0.isWhitespace }
        precondition(plain.contains("وكالة") || plain.contains("ةلاكو"), "Missing agency line "+String(plain.prefix(220)))
        precondition(text.contains("2026") && !text.contains("27"))
        if url.lastPathComponent.contains("الرشيد") {
            for (index, code) in selectedCodes.enumerated() {
                precondition(text.contains(code + "IQ00" + String(format: "%03d", index + 2)))
            }
            if bankCount == 4, let path = ProcessInfo.processInfo.environment["REFUND_PREVIEW_DIR"] {
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent("refund-letter.pdf"))
                let image = page.thumbnail(of: CGSize(width: 1190, height: 1684), for: .mediaBox)
                let bitmap = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
                try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("refund-letter.png"))
            }
        }
    }
}
print("Refund letters rendered and checked on one A4 page; CSV retains full value date.")

// مبالغ عقد مجمّعة في صف عربي واحد؛ قد يقسّم PDFKit قيمة الخلية عند التفاف النص.
do {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    var attachmentTemplate = CustomTransferTemplate()
    attachmentTemplate.attachments = "المرفقات: FIRSTITEM\r\nSECONDITEM"
    let attachmentText = attachmentTemplate.attachmentParagraph!
    precondition(attachmentText == "المرفقات:\nFIRSTITEM\nSECONDITEM")
    var attachmentBlocks = Array(blocks.prefix(4))
    attachmentBlocks.append(.paragraph(.init(text: "تجدون القائمتين مرفقتين.")))
    let attachments = TransferAdaptivePDF.customAttachmentBlocks(attachmentText)
    guard attachments.count == 2, case .paragraph(let heading) = attachments[0],
          case .paragraph(let items) = attachments[1] else { fatalError("Missing custom attachment styles") }
    precondition(heading.text == "المرفقات:" && heading.halfPoints == 24 && heading.bold)
    precondition(items.text == "FIRSTITEM\nSECONDITEM" && items.halfPoints == 22 && items.bold)
    attachmentBlocks.append(contentsOf: attachments)
    attachmentBlocks.append(contentsOf: blocks.suffix(2))
    let attachmentURL = directory.appendingPathComponent("attachments.pdf")
    try TransferAdaptivePDF.write(blocks: attachmentBlocks, destination: attachmentURL, sakkalBold: nil, group: false)
    if let path = ProcessInfo.processInfo.environment["REFUND_PREVIEW_DIR"] {
        try FileManager.default.copyItem(at: attachmentURL, to: URL(fileURLWithPath: path).appendingPathComponent("custom-attachments.pdf"))
    }
    let pdf = PDFDocument(url: attachmentURL)!
    precondition(pdf.pageCount == 1)
    let page = pdf.page(at: 0)!
    let firstItem = pdf.findString("FIRSTITEM", withOptions: []).first!
    let secondItem = pdf.findString("SECONDITEM", withOptions: []).first!
    let firstY = firstItem.bounds(for: page).midY, secondY = secondItem.bounds(for: page).midY
    precondition(firstY > secondY, "Attachment lines must descend the page: \(firstY), \(secondY)")
    for signed in ["", "+٢,٤٥٠", "−٢,٤٥٠"] {
        let total = signed.isEmpty ? "٢٥٣,١٩٠,٩١٥" : (signed.hasPrefix("+") ? "٢٥٣,١٩٣,٣٦٥" : "٢٥٣,١٨٨,٤٦٥")
        var headers = ["مبلغ نسبة ٥٪", "مبلغ نسبة ١٢٪"]
        var row = ["٧٤,٤٦٧,٩١٥", "١٧٨,\n٧٢٣,٠٠٠"]
        if !signed.isEmpty { headers.append("التعديل اليدوي"); row.append(signed) }
        headers.append("المجموع"); row.append(total)
        var contract = blocks
        contract[4] = .paragraph(.init(text: "نرجو تحويل مبلغ (\(total)) من (\(payer)) إلى (\(iban("RSHD", 3)))."))
        contract[5] = .table(.init(headers: headers, rows: [row]))
        let url = directory.appendingPathComponent(UUID().uuidString + ".pdf")
        try TransferAdaptivePDF.write(blocks: contract, destination: url, sakkalBold: nil, group: false, verifyNumericTableCells: true)
        try TransferAdaptivePDF.verify(url, required: [payer, iban("RSHD", 3), total])
        precondition(PDFDocument(url: url)?.pageCount == 1)
    }
    precondition(TransferAdaptivePDF.tableAmountKey("−٢,٤٥٠") == "-2450")
    precondition(TransferAdaptivePDF.tableAmountKey("٢\n+٤٥٠\n,") == "+2450")
    precondition(TransferAdaptivePDF.tableAmountKey("−٢,+٤٥٠") == nil)
    precondition(TransferAdaptivePDF.tableAmountKey("٢,٤٥٠+") == "+2450")
    precondition(TransferAdaptivePDF.tableAmountKey("٢,٤٥٠") == "2450")
}
print("Verified contract PDF cells, wrapped thousands and signed adjustments.")

// نقرأ النموذج الفعلي بعمود المبلغ الضيق وصفّ المجموع العريض.
do {
    let figures = TransferLetterFigures(month: "تشرين الأول 2026", foodFund: 0, foodTax: 0, foodCompany: 0,
        healthcare: 0, policeFundDonations: 0, sports: 0, incomeTax: 123_456_789, socialProtection: 98_765_432,
        contractNominalShare: nil, contractRetirement: 0, payrollCash: nil)
    let table = try TransferWordTables.treasury(figures, eastern: true)
    precondition(table.rows.map { ArabicText.latinDigits($0[2]) } == ["98,765,432", "123,456,789", "222,222,221"])
    let beneficiary = iban("RSHD", 3)
    let total = ReportSheet.easternDigits(try TransferWordValues.groupedAmount(figures.treasuryTotal))
    let body = try TransferLetterBody.render(id: "tax_social", custom: nil, values: [
        "المبلغ": total, "المبلغ كتابة": try ArabicAmountWords.dinars(Int64(figures.treasuryTotal)),
        "حسابنا": payer, "حساب المستفيد": beneficiary, "المستفيد": "مديرية خزينة الأنبار",
        "الشهر": "تشرين الأول", "السنة": "٢٠٢٦"
    ])
    let letter = Array(blocks.prefix(4)) + [.paragraph(.init(text: body)), .table(table)] + Array(blocks.suffix(2))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: url) }
    try TransferAdaptivePDF.write(blocks: letter, destination: url, sakkalBold: nil, group: false, verifyNumericTableCells: true)
    try TransferAdaptivePDF.verify(url, required: [payer, beneficiary, total])
    precondition(PDFDocument(url: url)?.pageCount == 1)
    if let path = ProcessInfo.processInfo.environment["REFUND_PREVIEW_DIR"] {
        let preview = URL(fileURLWithPath: path).appendingPathComponent("tax-social-letter.pdf")
        try FileManager.default.copyItem(at: url, to: preview)
    }
}
print("Verified tax and social protection PDF amounts, accounts and combined total.")

func checkDraftConflicts() throws {
    typealias Draft = CustomTransferTemplate
    var a = Draft()
    a.title = "مسودة تجريبية"
    a.account = "123456789012345"
    a.transferLink = .init(entity: "جهة", branch: "فرع", entryId: nil)
    var b = Draft()
    b.title = a.title
    let opening = try Draft.encode([a, b])
    b.footer = "تعديل ب"
    let latest = try Draft.mergingDraft(b, opening: opening, latest: opening, creating: false)
    a.footer = "تعديل أ"
    let merged = try Draft.mergingDraft(a, opening: opening, latest: latest, creating: false)
    let result = try Draft.decode(merged)
    precondition(result == [a, b])
    func reject(_ data: Data) {
        let attempt = try? Draft.mergingDraft(a, opening: opening, latest: data, creating: false)
        precondition(attempt == nil)
    }
    reject(merged)
    reject(try Draft.encode([b]))
    reject(Data([0]))
    var shared = a
    shared.id = UUID()
    shared.footer = "تغيير إعدادات الجهة"
    reject(try Draft.saving(shared, in: latest))
    shared.account = "123456789012346"
    let unrelated = try Draft.saving(shared, in: latest)
    let saved = try Draft.mergingDraft(a, opening: opening, latest: unrelated, creating: false)
    let all = try Draft.decode(saved)
    precondition(all == [a, b, shared])
    let collision = try? Draft.mergingDraft(b, opening: Data(), latest: merged, creating: true)
    precondition(collision == nil)
    print("PASS concurrent drafts, identity, deletion and beneficiary defaults")
}
try checkDraftConflicts()
