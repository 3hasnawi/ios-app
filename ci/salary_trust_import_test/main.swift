import Foundation
import ZIPFoundation
func rejected(_ action:()throws->Void) {
    do { try action();fatalError("Unsafe input was accepted") } catch {}
}
let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
let leaveFile = root.appendingPathComponent("leave.xlsx")
let leave = try LeavePayment.workbook(leaveFile)
let reopenedLeave = try LeavePayment.workbook(leaveFile)
precondition(leave == reopenedLeave && Set(leave.map(\.id)).count == 2)
precondition(leave[0].month == "اذار#1" && leave[0].note == "42" && leave[0].amount == 12345 && leave[0].year == 2024)
let later = try LeavePayment.entered(name: leave[0].name, rank: "", amount: "3200", month: "أيلول", year: "2026", note: "")
let mixed = [leave[1], later]
let appended = try LeaveRegister(rows: leave).importing(mixed, replacing: false)
let replaced = try appended.importing(mixed, replacing: true)
precondition(appended.rows == leave + [later] && replaced.rows == mixed)
let leaveData = try JSONEncoder().encode(LeaveRegister(rows: leave))
let leaveWrapped = try PropertyListSerialization.data(fromPropertyList: leaveData, format: .binary, options: 0)
let leaveSettings = [LeaveRegister.key: leaveWrapped]
let leaveCount = try LeaveRegister.backupCount(leaveSettings)
precondition(leaveCount == 2 && BackupFormat.exportVersion(for: leaveSettings) == 12)
precondition(BackupFormat.exportVersion(for: ["contractPayrollArchiveV1": Data()]) == 15)
let csv = root.appendingPathComponent("payroll.csv")
let content = "\u{FEFF}Name_m;net\r\n\"مثال; اسم\";1234\r\n\"اسم \"\"ثان\"\"\";5678"
try Data(content.utf8).write(to: csv)
let parsedCSV = try ExcelImporter.load(url: csv)
precondition(parsedCSV.employees.map(\.name) == ["مثال; اسم", "اسم \"ثان\""])
precondition(parsedCSV.employees.map(\.netSalary) == [1234, 5678])
let byteCount = content.utf8.count
let bounded = try BoundedFile.read(csv, limit: byteCount)
precondition(bounded == Data(content.utf8))
rejected { _ = try BoundedFile.read(csv, limit: byteCount - 1) }
let archive = try Archive(url: root.appendingPathComponent("ordinary.xlsx"), accessMode: .read)
let parts = try CheckedArchive.Index(archive)
let part = parts["xl/worksheets/sheet1.xml"]!
let xml = try CheckedArchive.data(part, from: archive, limit: part.uncompressedSize)
precondition(xml.count == Int(part.uncompressedSize))
rejected { _ = try CheckedArchive.data(part, from: archive, limit: part.uncompressedSize - 1) }
rejected { _ = try CheckedArchive.total([part, part], limit: part.uncompressedSize) }
let output = root.appendingPathComponent("worksheet-copy.xml")
try CheckedArchive.write(part, from: archive, to: output, limit: part.uncompressedSize)
rejected { try CheckedArchive.write(part, from: archive, to: output, limit: part.uncompressedSize) }
let savedXML = try Data(contentsOf: output)
precondition(savedXML == xml)
let damagedURL = root.appendingPathComponent("damaged.xlsx")
rejected { _ = try ExcelImporter.load(url: damagedURL) }
let damaged = try Archive(url: damagedURL, accessMode: .read)
let damagedEntry = try CheckedArchive.Index(damaged)["xl/worksheets/sheet1.xml"]!
let incomplete = root.appendingPathComponent("incomplete.xml")
rejected { try CheckedArchive.write(damagedEntry, from: damaged, to: incomplete, limit: part.uncompressedSize) }
precondition(!FileManager.default.fileExists(atPath: incomplete.path))
let ledger=try SalaryTrustSpreadsheet.read(root.appendingPathComponent("new.xlsx"))
precondition(ledger.version==2 && ledger.entries.count==3)
let paid=ledger.entries[0],unpaid=ledger.entries[1],review=ledger.entries[2]
precondition(paid.year==2027 && paid.month==11 && paid.legacyPaid && paid.remaining==0)
precondition(paid.caseStatus=="ملاحظة الملف" && paid.importedStatus=="صرف" && paid.importedPaymentDate=="تشرين الثاني2027")
precondition(unpaid.remaining==2000 && review.reviewPending && SalaryTrust.outstanding(ledger.entries)==2000)
let restored=try SalaryTrust.decode(SalaryTrust.encode(ledger));precondition(restored==ledger)
// نفس القارئ الذي يستدعيه زر الاستيراد في الإعدادات، وباسم ملف بلا شهر.
let detected=try ExcelImporter.load(url:root.appendingPathComponent("new.xlsx"))
precondition(detected.hasSalaryTrust && detected.employees.isEmpty && detected.deductions.isEmpty)
var candidate=ImportCandidate(url:root.appendingPathComponent("new.xlsx"),fileName:"new",kind:.salaryTrust,month:"",allowedKinds:[.salaryTrust,.skip],result:nil,staffCount:nil,error:nil,monthDetected:true)
candidate.trustLedger=ledger
precondition(!candidate.kind.needsMonth && candidate.month.isEmpty && !candidate.summary.isEmpty)
let ordinary=try ExcelImporter.load(url:root.appendingPathComponent("ordinary.xlsx"))
precondition(!ordinary.hasSalaryTrust && ordinary.employees.count==1)
precondition(!SheetParser.isSalaryTrustHeader(["الاسم","المبلغ","الشهر","السنة","الحالة","جهة التنفيذ"]))
rejected {_ = try ExcelImporter.load(url:root.appendingPathComponent("mixed.xlsx"))}
let malformedTrust=try ExcelImporter.load(url:root.appendingPathComponent("missing-year.xlsx"))
precondition(malformedTrust.hasSalaryTrust && malformedTrust.employees.isEmpty)
rejected {_ = try SalaryTrustSpreadsheet.read(root.appendingPathComponent("missing-year.xlsx"))}
var old=unpaid
old.id=UUID().uuidString;old.note="ملاحظة قديمة";old.caseStatus="حالة قديمة";old.importedPaymentDate=nil
old.payments=[.init(id:UUID().uuidString,amount:300,bookNumber:"",bookDate:"2026-11-02",note:"")]
let book=UUID().uuidString;old.bookIds=[book]
let legacy=SalaryTrust.Ledger(entries:[old],openingImported:true)
let oldData=try SalaryTrust.encode(legacy)
precondition(!String(decoding:oldData,as:UTF8.self).contains("importedPaymentDate"))
let legacyRestored=try SalaryTrust.decode(oldData)
precondition(legacyRestored==legacy)
let replacement=try SalaryTrust.replacing(with:ledger,existing:SalaryTrust.decode(oldData))
precondition(replacement.entries[1].id==old.id && replacement.entries[1].bookIds==[book])
precondition(replacement.entries[1].payments==old.payments && replacement.entries[1].note==old.note && replacement.entries[1].caseStatus==old.caseStatus)
precondition(replacement.entries[1].remaining==1700 && old.payments.count==1)
var november = unpaid
november.id = UUID().uuidString; november.year = 2026; november.month = 11
let octoberReplay = try SalaryTrust.addingCash([november], period: 202610, to: legacy)
precondition(octoberReplay == legacy)
let added = try SalaryTrust.addingCash([november], period: 202611, to: legacy)
precondition(added.entries.count == 2 && added.entries[0] == old)
var partialCashPayment = old.payments[0]
partialCashPayment.id = UUID().uuidString
var edited = added
edited.entries[1].payments = [partialCashPayment]
edited.entries[1].note = "اختبار"
do {
    var original = november
    original.name = "أحمد محمد خليل العسافي"
    original.amount = 1_000_000
    original.cashUnifiedId = "71028"
    var corrected = original
    corrected.name = "أحمد محمد خليل حسن العسافي"
    corrected.cashUnifiedId = nil
    corrected.id = UUID().uuidString
    var paid = try SalaryTrust.addingCash([original], period: 202611, to: legacy)
    var payment = partialCashPayment
    payment.amount = 600_000
    paid.entries[1].payments = [payment]
    paid.entries[1].bookIds = [book]
    let pending = try SalaryTrust.addingCash([corrected], period: 202611, to: paid)
    let held = try SalaryTrust.decode(SalaryTrust.encode(pending))
    precondition(held.entries[1].cashDetached == true && held.entries[2].nameReviewIds == [original.id])
    precondition(held.entries[2].remaining == 0 && held.entries[2].reviewPending && !held.entries[2].canDelete)
    var expectedRow = corrected
    expectedRow.automaticCash = true
    expectedRow.locallyManaged = true
    precondition(held.cashMonths?.last?.rows == [expectedRow])
    rejected { _ = try SalaryTrust.recordingPayments(in: held, personID: ArabicText.matchKey(corrected.name), amounts: [corrected.id: 1]) }
    rejected { _ = try SalaryTrust.resolveName(held, newID: corrected.id, oldID: old.id) }
    let again = try SalaryTrust.addingCash([corrected], period: 202611, to: held)
    precondition(again == held)
    let same = try SalaryTrust.resolveName(again, newID: corrected.id, oldID: original.id)
    precondition(same.entries.count == 2 && same.entries[0] == old && same.entries[1].remaining == 400_000)
    precondition(same.entries[1].id == original.id && same.entries[1].payments == [payment] && same.entries[1].bookIds == [book])
    precondition(same.cashMonths?.last?.rows.first?.id == original.id && same.entries[1].name == corrected.name)
    let reimported = try SalaryTrust.addingCash([corrected], period: 202611, to: same)
    precondition(reimported == same)
    let different = try SalaryTrust.resolveName(held, newID: corrected.id, oldID: nil)
    let checked = try SalaryTrust.addingCash([corrected], period: 202611, to: different)
    precondition(checked == different && checked.entries[2].remaining == 1_000_000 && checked.entries[1].payments == [payment])
    let cancelled = try SalaryTrust.cancelling(held, entryID: original.id, paymentID: payment.id, reason: "اختبار")
    precondition(cancelled.entries[2].nameReviewIds == nil && cancelled.cancelledPayments?.last?.payment == payment)
    corrected.amount = 500_000
    let smaller = try SalaryTrust.resolveName(SalaryTrust.addingCash([corrected], period: 202611, to: paid), newID: corrected.id, oldID: original.id)
    precondition(smaller.entries[1].cashDetached == true && smaller.entries[1].remaining == 0 && smaller.entries[1].paid == 600_000)
    corrected.name = "اسم مختلف تماماً"
    corrected.cashUnifiedId = "71028"
    let number = try SalaryTrust.addingCash([corrected], period: 202611, to: paid)
    precondition(number.entries.last?.nameReviewIds == [original.id])
    corrected.cashUnifiedId = nil
    let missingNumber = try SalaryTrust.addingCash([corrected], period: 202611, to: number)
    precondition(missingNumber.entries.last?.nameReviewIds == [original.id])
    print("PASS trust name correction, hold, original payment/ID/book, independent alternative, replay, overpayment, cancellation, unified number")
}
let replay = try SalaryTrust.addingCash([november], period: 202611, to: edited)
precondition(replay == edited && replay.entries[1].remaining == 1700)
rejected { _ = try SalaryTrust.addingCash([november,november], period: 202611, to: edited) }
var changed = november
changed.amount += 1
changed.rank = "رتبة جديدة"
changed.workplace = "موقع جديد"
changed.caseStatus = "تحديث"
let revised = try SalaryTrust.addingCash([changed], period: 202611, to: edited)
precondition(revised.entries[1].remaining == 1701 && revised.entries[1].caseStatus == changed.caseStatus && revised.entries[1].workplace == changed.workplace)
precondition(revised.entries[1].payments == edited.entries[1].payments && revised.entries[1].note == "اختبار")
changed.amount = 200
let less = try SalaryTrust.addingCash([changed], period: 202611, to: revised)
let smaller = SalaryTrust.CashCheck(report: try SalaryTrust.decode(SalaryTrust.encode(less)))
precondition(smaller.excluded == [november.id] && smaller.report.entries.last?.amount == 200 && smaller.warnings.first?.contains("100") == true)
let disappeared = try SalaryTrust.addingCash([], period: 202611, to: less)
let history = try SalaryTrust.decode(SalaryTrust.encode(disappeared))
precondition(history.entries[1].remaining == 0 && history.entries[1].payments == edited.entries[1].payments)
precondition(SalaryTrust.CashCheck(report: history).report.entries == legacy.entries)
let returned = try SalaryTrust.addingCash([november], period: 202611, to: history)
precondition(returned == edited)
print("PASS reprice, retained payment, excluded conflict, card and cash again")
let preserved = try SalaryTrust.replacing(with: ledger, existing: edited)
precondition(preserved.entries.contains(edited.entries[1]))
rejected {var bad=ledger;bad.entries[0].payments=old.payments;try SalaryTrust.validate(bad)}
rejected {_ = try SalaryTrustSpreadsheet.read(root.appendingPathComponent("bad.xlsx"))}
rejected {_ = try SalaryTrustSpreadsheet.read(root.appendingPathComponent("duplicate.xlsx"))}
let numeric=try SalaryTrustSpreadsheet.read(root.appendingPathComponent("dates.xlsx"))
let numeric1904=try SalaryTrustSpreadsheet.read(root.appendingPathComponent("dates1904.xlsx"))
precondition(numeric.entries[0].importedPaymentDate=="2026/11/08")
precondition(numeric1904.entries[0].importedPaymentDate=="2026/11/08")
precondition(SalaryTrustExcelDate.text("46334",cellType:"s",uses1904:false)=="46334")
precondition(SalaryTrust.importedDisposition("تم الصرف") == .paid)
precondition(SalaryTrust.importedDisposition("غير مصروف") == .unpaid)
precondition(SalaryTrust.importedDisposition("صرف جزئي") == .review)
var dateOnly=SalaryTrustImportRows()
dateOnly.append(["الاسم","المبلغ","الشهر","السنة","الحالة","ملاحظات4","تاريخ الصرف"])
dateOnly.append(["منتسب وهمي", "1000", "تشرين الثاني", "2027", "", "صرف", "تشرين الثاني2027"])
let dateOnlyLedger=try dateOnly.result()
precondition(!dateOnlyLedger.entries[0].legacyPaid && dateOnlyLedger.entries[0].remaining==1000)
var missingStatus=SalaryTrustImportRows()
missingStatus.append(["الاسم","المبلغ","الشهر","السنة"])
missingStatus.append(["منتسب وهمي","1000","تشرين الثاني","2027"])
rejected {_ = try missingStatus.result()}
let request=SalaryTrustReportRequest(entries:ledger.entries,month:"كل الأشهر",status:"كل الحالات",query:"",ledgerData:try SalaryTrust.encode(ledger),preview:true)
let sheet=try SalaryTrustReport.sheet(request)
precondition(sheet.columns.count==10 && sheet.rows.count==4 && sheet.rows.allSatisfy{$0.count==10})
precondition(sheet.rows[0][4]=="صرف" && sheet.rows[0][8]=="ملاحظة الملف" && sheet.rows[0][9]=="تشرين الثاني2027")
precondition(sheet.rows[3][7]=="2,000", "Unexpected fictional total: \(sheet.rows[3][7])")
let property=try PropertyListSerialization.data(fromPropertyList:SalaryTrust.encode(ledger),format:.binary,options:0)
precondition(BackupFormat.exportVersion(for:[SalaryTrust.settingsKey:property])==11)
precondition(BackupFormat.exportVersion(for:[:])==5 && BackupFormat.supports(5) && BackupFormat.supports(10) && BackupFormat.supports(11) && !BackupFormat.supports(7))
let manifest=BackupFormat.Manifest(version:11,createdAt:Date(),months:[],employees:0,deductions:0,staff:0,accounts:0,books:0,salaryTrustEntries:3)
precondition(manifest.hasData);try BackupFormat.validateTrust(ledger,manifest:manifest)
rejected {var bad=manifest;bad.salaryTrustEntries=2;try BackupFormat.validateTrust(ledger,manifest:bad)}
rejected {var bad=manifest;bad.version=10;try BackupFormat.validateTrust(ledger,manifest:bad)}
rejected {try BackupFormat.validateTrust(nil,manifest:manifest)}
rejected {var empty=manifest;empty.salaryTrustEntries=0;try BackupReplacement.checkMissingData(empty,previous:manifest)}
let savedManifest=try JSONEncoder().encode(manifest)
let roundTrip=try JSONDecoder().decode(BackupFormat.Manifest.self,from:savedManifest)
precondition(roundTrip.salaryTrustEntries==3 && roundTrip.hasData)
let oldManifest=BackupFormat.Manifest(version:5,createdAt:Date(),months:[],employees:0,deductions:0,staff:0)
let oldManifestData=try JSONEncoder().encode(oldManifest)
let oldManifestRestored=try JSONDecoder().decode(BackupFormat.Manifest.self,from:oldManifestData)
precondition(oldManifestRestored.salaryTrustEntries==nil)
try BackupFormat.validateTrust(legacy,manifest:oldManifestRestored)
// التجميع لا يدمج القيود المالية أو يسقط شهراً، حتى عند اختلاف المسافات أو السنة.
var priorUnpaid=unpaid
priorUnpaid.id=UUID().uuidString;priorUnpaid.name="  منتسب  وهمي أ  "
priorUnpaid.year=2026;priorUnpaid.amount=2500
var priorReview=review
priorReview.id=UUID().uuidString;priorReview.name=paid.name
let groupedLedger=SalaryTrust.Ledger(version:2,entries:[priorUnpaid,paid,unpaid,priorReview],openingImported:true)
let monthlyTrust = try SalaryTrustReport.monthlySheet(groupedLedger, period: 202711)
precondition(monthlyTrust.entityDeduction && monthlyTrust.columns.map(\.title) == ["ت","الرتبة","الاسم الكامل","المبلغ","محل العمل"])
precondition(monthlyTrust.rows.map { $0[2] } == [paid.name, unpaid.name] && monthlyTrust.amounts == [Double(paid.amount), Double(unpaid.amount)])
let groupedData=try SalaryTrust.encode(groupedLedger)
let people=SalaryTrust.people(groupedLedger.entries)
precondition(people.count==2)
let person=people.first{$0.id==ArabicText.matchKey(paid.name)}!
precondition(person.entries.map(\.id)==[priorReview.id,paid.id,priorUnpaid.id])
precondition(person.total==6500 && person.paid==1000 && person.remaining==2500 && person.reviewTotal==3000)
precondition(person.entryIDs==Set([priorUnpaid.id,paid.id,priorReview.id]))
precondition(Set(people.flatMap(\.entries).map(\.id))==Set(groupedLedger.entries.map(\.id)))
precondition(people.reduce(Int64(0)){$0+$1.remaining}==SalaryTrust.outstanding(groupedLedger.entries))
let monthlyPeople=SalaryTrust.people(SalaryTrust.filtered(groupedLedger.entries,month:202711,status:.paid,search:""))
precondition(monthlyPeople.count==1 && monthlyPeople[0].entries.count==1 && monthlyPeople[0].total==1000)
precondition(people.first{$0.id==monthlyPeople[0].id}!.entries.count==3)
let groupedRoundTrip=try SalaryTrust.decode(groupedData)
precondition(groupedRoundTrip==groupedLedger)
// Read the actual export, including an unpaid month without a receipt.
let exportLedger = SalaryTrust.Ledger(entries: [old, priorUnpaid], openingImported: true)
let exportData = try SalaryTrust.encode(exportLedger)
let fullRequest = SalaryTrustReportRequest(entries: exportLedger.entries, month: "", status: "", query: "", ledgerData: exportData, preview: false, fullExcel: true, bookTitles: [UUID(uuidString: book)!: "كتاب تجريبي"])
let exported = try await SalaryTrustReport.makeExcel(fullRequest)
defer { try? FileManager.default.removeItem(at: exported.deletingLastPathComponent()) }
let exportedArchive = try Archive(url: exported, accessMode: .read)
let exportedParts = try CheckedArchive.Index(exportedArchive)
func sheetXML(_ path: String) throws -> String {
    let element = exportedParts[path]!
    return String(decoding: try CheckedArchive.data(element, from: exportedArchive, limit: element.uncompressedSize), as: UTF8.self)
}
let workbook = try sheetXML("xl/workbook.xml")
let summaryXML = try sheetXML("xl/worksheets/sheet1.xml")
let movementXML = try sheetXML("xl/worksheets/sheet3.xml")
precondition(movementXML.contains(old.payments[0].id) && !movementXML.contains("r=\"J3\""))
let detailXML = try sheetXML("xl/worksheets/sheet2.xml")
precondition(workbook.contains("تفاصيل القيود والصرف") && summaryXML.contains(old.name))
precondition(detailXML.contains("كتاب تجريبي") && detailXML.contains(old.payments[0].bookDate))
precondition(detailXML.contains(#"r="J2" s="6"><v>300</v>"#) && detailXML.contains(priorUnpaid.name))
let selectedRequest = SalaryTrustReportRequest(entries: [old], month: "", status: "", query: "", ledgerData: exportData, preview: true)
let selectedStatement = try SalaryTrustReport.sheet(selectedRequest)
precondition(selectedStatement.rows.count == 2 && selectedStatement.rows[0][1] == old.name && selectedStatement.rows[0][7] == "1,700")
print("Full Apple trust workbook and selected statement verified with partial and unpaid entries")
let legacyPerson=SalaryTrust.people(legacy.entries)[0]
precondition(legacyPerson.paid==300 && legacyPerson.remaining==1700)
precondition(SalaryTrust.people([]).isEmpty)
print("Person grouping, per-month details, filtered selection, review totals and legacy partial payments passed")
try await MainActor.run {
    let defaults=UserDefaults.standard
    let previous=defaults.data(forKey:SalaryTrust.settingsKey)
    defer {
        if let previous {defaults.set(previous,forKey:SalaryTrust.settingsKey)}
        else {defaults.removeObject(forKey:SalaryTrust.settingsKey)}
        ImportCenter.shared.isBusy=false;BackupManager.shared.isWorking=false;StaffImportState.shared.isImporting=false
    }
    var test = edited
    let extra = SalaryTrust.Payment(id: UUID().uuidString, amount: 1700, bookNumber: "123", bookDate: "2026-11-10", note: "اختبار")
    test.entries[1].payments.append(extra)
    test.entries[1].bookIds = [book]
    let before = try SalaryTrust.encode(test)
    defaults.set(before,forKey:SalaryTrust.settingsKey)
    precondition(!test.entries[1].canDelete && !edited.entries[1].canDelete)
    rejected { try SalaryTrustStore.save(legacy, expected: before) }
    rejected { var bad = test; bad.entries[1].payments = []; try SalaryTrustStore.save(bad, expected: before) }
    rejected { _ = try SalaryTrust.cancelling(test, entryID: november.id, paymentID: extra.id, reason: "   ") }
    let next = try SalaryTrust.cancelling(test, entryID: november.id, paymentID: extra.id, reason: "  خطأ  ")
    try SalaryTrustStore.save(next, expected: before)
    let restored = try SalaryTrustStore.load()
    let record = restored.cancelledPayments!.first!
    precondition(restored.entries[0] == old && restored.cashMonths == test.cashMonths)
    precondition(record.payment == extra && record.reason == "خطأ" && SalaryTrust.validDate(record.cancelledOn))
    precondition(restored.entries[1].remaining == 1700 && restored.entries[1].payments == [partialCashPayment])
    rejected { _ = try SalaryTrust.cancelling(restored, entryID: november.id, paymentID: extra.id, reason: "مكرر") }
    rejected { var bad = test; bad.cancelledPayments = [record]; try SalaryTrust.validate(bad) }
    let linked = try SalaryTrust.cancelling(restored, entryID: november.id, paymentID: partialCashPayment.id, reason: "اختبار")
    precondition(!linked.entries[1].canDelete && linked.entries[1].bookIds == [book] && linked.entries[1].remaining == 2000)
    let activeAgain = try SalaryTrust.cancelling(less, entryID: november.id, paymentID: partialCashPayment.id, reason: "اختبار")
    let absent = try SalaryTrust.cancelling(history, entryID: november.id, paymentID: partialCashPayment.id, reason: "اختبار")
    precondition(activeAgain.entries[1].remaining == 200 && absent.entries[1].remaining == 0)
    var imported = added
    imported.entries[1].legacyPaid = true
    imported.entries[1].importedPaymentDate = "2026-11-23"
    precondition(!imported.entries[1].canDelete)
    let cleared = try SalaryTrust.cancelling(imported, entryID: november.id, paymentID: "legacy", reason: "تصحيح")
    precondition(cleared.entries[1].canDelete && cleared.cancelledPayments?.first?.importedPaymentDate == "2026-11-23")
    defaults.set(try SalaryTrust.encode(cleared),forKey:SalaryTrust.settingsKey)
    var deleted = cleared
    deleted.entries.removeLast()
    try SalaryTrustStore.save(deleted, expected: SalaryTrust.encode(cleared))
    let finalLedger = try SalaryTrustStore.load()
    precondition(finalLedger.cancelledPayments == cleared.cancelledPayments)
    print("PASS deletion guard, linked, full, partial, legacy, repeat, detached and cancellation history after reload")
    defaults.set(oldData,forKey:SalaryTrust.settingsKey)
    ImportCenter.shared.isBusy=true
    try SalaryTrustStore.replaceFromImport(ledger,expected:oldData)
    let saved=defaults.data(forKey:SalaryTrust.settingsKey)!
    let updated=try SalaryTrust.decode(saved)
    precondition(updated.entries.count==3 && updated.entries[1].id==old.id && updated.entries[1].bookIds==[book])
    let changes=BackupManager.shared.changes
    rejected {try SalaryTrustStore.replaceFromImport(ledger,expected:oldData)}
    BackupManager.shared.isWorking=true
    rejected {try SalaryTrustStore.replaceFromImport(ledger,expected:saved)}
    BackupManager.shared.isWorking=false;StaffImportState.shared.isImporting=true
    rejected {try SalaryTrustStore.replaceFromImport(ledger,expected:saved)}
    StaffImportState.shared.isImporting=false;ImportCenter.shared.isBusy=false
    rejected {try SalaryTrustStore.replaceFromImport(ledger,expected:saved)}
    precondition(defaults.data(forKey:SalaryTrust.settingsKey)==saved && BackupManager.shared.changes==changes)
}
print("Settings import detection without a month, whole-ledger replacement, preserved links and stale/busy save rejection passed")
print("Trust XLSX import, future months, notes/date, status, replacement, legacy, report and standalone backup checks passed")
if FileManager.default.fileExists(atPath:root.appendingPathComponent("private.xlsx").path) {
    struct Expected:Decodable {let name:String,rank:String,workplace:String;let amount:Int64;let note:String,status:String,date:String}
    do {
        let detected=try ExcelImporter.load(url:root.appendingPathComponent("private.xlsx"))
        guard detected.hasSalaryTrust,detected.employees.isEmpty,detected.deductions.isEmpty else {throw ImportError.cannotOpen("private routing")}
        let actual=try SalaryTrustSpreadsheet.read(root.appendingPathComponent("private.xlsx"))
        let expected=try JSONDecoder().decode([Expected].self,from:Data(contentsOf:root.appendingPathComponent("private-expected.json")))
        guard actual.entries.count==expected.count else {throw ImportError.cannotOpen("private row count")}
        for (e,x) in zip(actual.entries,expected) {
            guard e.name==x.name,e.rank==x.rank,e.workplace==x.workplace,e.amount==x.amount,e.caseStatus==x.note,e.importedStatus==x.status,(e.importedPaymentDate ?? "")==x.date else {throw ImportError.cannotOpen("private fields mismatch")}
        }
        print("Private workbook verified locally: \(actual.entries.count) entries; all fields match; no personal data printed")
    } catch {fputs("Private workbook validation failed; no personal data printed\n",stderr);exit(1)}
}

var examined = 0
do {
    _ = try SalaryTrust.filtered(groupedLedger.entries, month: 0, status: .all, search: "") {
        examined += 1
        if examined == 2 { throw CancellationError() }
    }
    fatalError("Cancelled trust search completed")
} catch is CancellationError { precondition(examined == 2) }

// Payroll changes are scoped to a single period, including on replay.
do {
    var dec = november
    dec.id = UUID().uuidString; dec.month = 12; dec.caseStatus = ""; dec.note = ""; dec.bookIds = nil
    dec.importedStatus = ""; dec.importedPaymentDate = nil
    func payroll(_ method: String) throws -> [SalaryTrust.Entry] {
        try ["تجريبي أول", "تجريبي ثان"].compactMap { name in
            try SalaryTrustCash.entry(period: 202611, payment: method, name: name, rank: "رتبة", workplace: "قسم",
                net: 1000, columns: .init(headers: ["صافي الراتب", "ملاحظات"], values: ["1000", name == "تجريبي أول" ? "مراجعة" : ""]))
        }
    }
    let cash = try payroll("كاش"), cards = try payroll("بطاقة")
    let marked = cash[0], clean = cash[1]
    precondition(marked.caseStatus == "مراجعة" && cards.isEmpty)
    let pair = try SalaryTrust.addingCash(cash, period: 202611, to: legacy)
    let before = SalaryTrust.CashCheck(report: pair)
    precondition(before.excluded.isEmpty && before.report.entries.count == 3 && marked.note.isEmpty)
    // Both employees are now paid by card. A complete payroll yields zero cash rows.
    let replay = try SalaryTrust.addingCash(cards, period: 202611, to: SalaryTrust.decode(SalaryTrust.encode(pair)))
    precondition(replay.entries.count == 2 && replay.entries.last?.id == marked.id && replay.entries.last?.cashDetached == true && replay.entries.last?.automaticCash == true)
    let diff = SalaryTrust.CashCheck(report: replay)
    precondition(diff.excluded == [marked.id] && diff.warnings.count == 1 && diff.warnings[0].contains(marked.name))
    precondition(SalaryTrust.outstanding(replay.entries) - SalaryTrust.outstanding(legacy.entries) == 0)
    var monthly = SalaryTrustReportRequest(entries: [], month: "", status: "", query: "",
        ledgerData: try SalaryTrust.encode(replay), preview: true, cashCheck: diff, monthlyPeriod: 202611)
    let sheet = try SalaryTrustReport.transferSheet(monthly, period: 202611)
    monthly.cashCheck?.invalidPeriods.insert(202611)
    rejected { _ = try SalaryTrustReport.transferSheet(monthly, period: 202611) }
    precondition(sheet.rows.isEmpty && diff.report == legacy)
    let annual = SalaryTrustReportRequest(entries: replay.entries, month: "", status: "", query: "",
        ledgerData: try SalaryTrust.encode(replay), preview: false, cashCheck: diff, excelYear: 2026)
    let file = try await SalaryTrustReport.makeExcel(annual)
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let workbook = try Archive(url: file, accessMode: .read)
    let item = try CheckedArchive.Index(workbook)["xl/worksheets/sheet11.xml"]!
    let xml = String(decoding: try CheckedArchive.data(item, from: workbook, limit: item.uncompressedSize), as: UTF8.self)
    precondition(!xml.contains(marked.name) && !xml.contains(clean.name) && xml.contains("<f>0</f><v>0</v>"))
    print("PASS November two cards: retained status and ID, one notice, balance 0, statement and Excel 0")
    let both = try SalaryTrust.addingCash([dec], period: 202612, to: added)
    let card = try SalaryTrust.addingCash([], period: 202612, to: both)
    precondition(card.entries == added.entries && card.cashMonths?.last?.rows.isEmpty == true)
    var other = dec; other.id = UUID().uuidString; other.name = "بديل وهمي"
    let swapped = try SalaryTrust.addingCash([other], period: 202612, to: both)
    precondition(swapped.entries.count == both.entries.count && swapped.entries.last?.name == other.name)
    var jan = dec; jan.id = UUID().uuidString; jan.year = 2027; jan.month = 1
    let next = try SalaryTrust.addingCash([jan], period: 202701, to: card)
    precondition(next.entries.last?.month == 1 && next.entries.dropLast().elementsEqual(added.entries))
    let check = SalaryTrust.CashCheck(report: card)
    precondition(check.matchedPeriods.contains(202612) && check.report.entries == added.entries)
    for mode in 0...7 {
        var saved = both
        let i = saved.entries.count - 1
        switch mode {
        case 0,1:
            var payment = partialCashPayment; payment.id = UUID().uuidString
            payment.amount = mode == 0 ? 1 : dec.amount; payment.bookDate = "2027-01-12"; payment.bookNumber = "QA-12"
            saved.entries[i].payments = [payment]
        case 2: saved.entries[i].legacyPaid = true
        case 3: saved.entries[i].note = "يدوي"
        case 4: saved.entries[i].bookIds = [book]
        case 5: saved.entries[i].caseStatus = "مراجعة"
        case 6: saved.entries[i].reviewPending = true
        default: saved.entries[i].automaticCash = false
        }
        let after = try SalaryTrust.addingCash([], period: 202612, to: SalaryTrust.decode(SalaryTrust.encode(saved)))
        var retained = saved.entries[i]; retained.cashDetached = true
        precondition(after.entries[i] == retained)
        let audit = SalaryTrust.CashCheck(report: after)
        precondition(audit.excluded == [dec.id] && audit.report.entries == added.entries && audit.warnings.count == 1)
    }
    var names = SalaryTrust.CashNames()
    names.record(dec.name); names.record(dec.name)
    rejected { try names.check([dec]) }
    print("PASS monthly cash isolation, replay, protected entries and duplicate names")
}
