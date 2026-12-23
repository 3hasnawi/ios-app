import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

let columns: [ReportSheet.Column] = [
    .init(title: "ت", width: 5, kind: .serial),
    .init(title: "الاسم الكامل", width: 18, kind: .text),
    .init(title: "المبلغ", width: 14, kind: .amount),
    .init(title: "التفاصيل", width: 20, kind: .text)
]
let longName = "منتسب وهمي ذو اسم طويل لا يجوز اختصاره في الكشف"
let rows = [["1", longName, "", "ملاحظة أولى"], ["2", "اسم وهمي", "", "ملاحظة ثانية"]]
let sheet = ReportSheet(header: "رأس وهمي", title: "كشف تجريبي", columns: columns, rows: rows, amounts: [1200, 2500])
try XLSXWriter.validate(sheet)
let xml = XLSXWriter.worksheet(sheet)
precondition(XMLParser(data: Data(xml.utf8)).parse())
precondition(XMLParser(data: Data(XLSXWriter.styles.utf8)).parse())
precondition(xml.contains(longName))
precondition(XLSXWriter.rowHeight(rows[0], columns: columns) > 24)
precondition(xml.contains("<c r=\"B4\" s=\"11\"") && xml.contains("<c r=\"B5\" s=\"15\""))
precondition(xml.contains("<c r=\"C5\" s=\"13\""))
precondition(xml.contains("SUM(C4:C5)") && xml.contains("<v>3700</v>"))
precondition(XLSXWriter.styles.contains("FFF3F7FB") && XLSXWriter.styles.contains("11.5"))
precondition(XLSXWriter.styles.contains("#,##0.###############"))
precondition(XLSXWriter.number(1e30) == "1e+30")
var tax = sheet
tax.workbookNumbers = [3: [1200.45, 1200.5]]
tax.wholeDinarWorkbookNumbers = true
let taxXML = XLSXWriter.worksheet(tax.fitted())
precondition(taxXML.contains(#"<c r="D4" s="18"><v>1200.45</v></c>"#))
precondition(taxXML.contains(#"<c r="D5" s="19"><v>1200.5</v></c>"#))
precondition(XLSXWriter.styles.components(separatedBy: #"<xf numFmtId="3" "#).count == 3)
var bad = sheet
bad.amounts = [0.5, 2500]
try XLSXWriter.validate(bad)
precondition(XLSXWriter.worksheet(bad).contains("<v>0.5</v>"))
bad.amounts = [-999_999_999, 999_999_998]
precondition(bad.fitted().columns[2].width >= 19)
bad.amounts = [.infinity, 0]
do { try XLSXWriter.validate(bad); fatalError("Nonfinite amount accepted") } catch { }
bad = sheet
bad.rows[0][1] = String(repeating: "اسم ", count: 9000)
do { try XLSXWriter.validate(bad); fatalError("Overlong row accepted") } catch { }
print("Excel report wrapping, styling and numeric safety tests passed with fictional data")

let deductionColumns: [ReportSheet.Column] = [
    .init(title: "ت", width: 5, kind: .serial), .init(title: "الرتبة", width: 11, kind: .text),
    .init(title: "الاسم الكامل", width: 34, kind: .text), .init(title: "المبلغ", width: 14, kind: .amount),
    .init(title: "رقم وتاريخ الاضبارة", width: 32, kind: .text)
]
let compact = ReportSheet(header: "رأس وهمي", title: "استقطاعات تجريبية", columns: deductionColumns,
    rows: [["1", "مفوض", "أحمد سامر محمود", "", "١٢٣"], ["2", "شرطي", "علي حسن ناصر", "", "١٢٤"]],
    amounts: [125000, 130000], entityDeduction: true, deductionList: true)
precondition(compact.fitted().deductionList)
try XLSXWriter.validate(compact)
let compactXML = XLSXWriter.worksheet(compact.fitted())
precondition(compactXML.contains("<row r=\"4\" ht=\"20\"") && compactXML.contains("<row r=\"5\" ht=\"20\""))
for column in ["B", "C", "E"] {
    precondition(compactXML.contains("<c r=\"\(column)4\" s=\"11\""))
    precondition(compactXML.contains("<c r=\"\(column)5\" s=\"15\""))
}
precondition(compactXML.contains("<c r=\"D4\" s=\"16\"") && compactXML.contains("<c r=\"D5\" s=\"17\""))
precondition(compactXML.contains("r=\"A4\" s=\"20\"") && compactXML.contains("r=\"A5\" s=\"21\""))
precondition(compactXML.contains("SUM(D4:D5)") && compactXML.contains("<v>255000</v>"))
precondition(XLSXWriter.styles.contains("<cellXfs count=\"22\">"))
var agencyList = compact
agencyList.executionHeading = ("قائمة استقطاعات جهة تجريبية", "تشرين الثاني ٢٠٢٦", 2)
agencyList.rows[0][4] = "إضبارة ٣٤ في ١٢ / ٥ / ٢٠٢٦"
let agencyXML = XLSXWriter.worksheet(agencyList.fitted())
precondition(agencyXML.contains("قيادة شرطة محافظة الانبار / قسم الحسابات") && agencyXML.contains("<row r=\"1\" ht=\"15\""))
precondition(agencyXML.contains("<row r=\"4\" ht=\"15\"") && agencyXML.contains("<row r=\"5\" ht=\"15\""))
precondition(agencyXML.contains("A2:D2") && agencyXML.contains("تشرين الثاني ٢٠٢٦") && !agencyXML.contains(compact.title))
precondition(agencyXML.contains("مجموع الاستقطاعات") && !agencyXML.contains("قيود") && !agencyXML.contains("(د.ع)") && agencyXML.contains("SUM(D4:D5)"))
print("Deduction Excel fields share bold 11.5 styles, 20-point rows and unchanged numerical totals")

let healthLongName = String(repeating: "اسم وهمي طويل ", count: 8)
let healthRows = [ReportRow(name: healthLongName, rank: "موظف", amount: 3500), ReportRow(name: "موظف وهمي", rank: "موظف", amount: 3700)]
let healthXML = try HealthCareReport.sheet(healthRows, month: "2026", others: false)
precondition(healthXML.contains(healthLongName))
precondition(healthXML.contains("r=\"C3\" s=\"7\""))
precondition(healthXML.contains("r=\"C4\" s=\"10\""))
precondition(healthXML.contains("r=\"E4\" s=\"5\""))
precondition(!healthXML.contains("r=\"3\" ht=\"24\""))
precondition(HealthCareReport.styles.contains("wrapText=\"1\""))
do {
    _ = try HealthCareReport.sheet([ReportRow(name: "اسم", rank: "موظف", amount: .infinity)], month: "2026", others: false)
    fatalError("Invalid health amount accepted")
} catch { }
print("Health care Excel wrapping and warning cell tests passed")

// An account can change while its last four digits and the bank name stay the same.
let oldAccount = SalaryAuditAccount(bank: "مصرف تجريبي", iban: "IQ00TEST000000000001234")
let newAccount = SalaryAuditAccount(bank: oldAccount.bank, iban: "IQ00TEST000000000991234")
let emptyAccount = SalaryAuditAccount(bank: "", iban: "")
let renamedBank = SalaryAuditAccount(bank: "مصرف تجريبي آخر", iban: oldAccount.iban)
precondition(SalaryBankChange(before: oldAccount, after: oldAccount) == nil)
precondition(SalaryBankChange(before: oldAccount, after: renamedBank) != nil)
precondition(SalaryBankChange(before: oldAccount, after: .init(bank: "", iban: oldAccount.iban)) != nil)
let comparison = SalaryBankChange(before: oldAccount, after: newAccount)!
let missing = SalaryBankChange(before: newAccount, after: emptyAccount)!
let bankRows = [comparison, missing].enumerated().map { i, change in
    SalaryChange(id: i, key: "test", name: "اسم تجريبي", rank: "", workplace: "", before: 100, after: 100, reasons: [], bankChange: change)
}
let bankSheet = AuditExport.salarySheet(.bank, bankRows, from: "أيلول", to: "تشرين الأول")
precondition(bankSheet.title.contains("السابق أيلول") && bankSheet.title.contains("الجديد تشرين الأول"))
precondition(bankSheet.bankComparison && !bankSheet.landscape && bankSheet.columns.count == 4)
precondition(Array(bankSheet.rows[0].suffix(2)) == [oldAccount.bank+"\n"+oldAccount.iban, newAccount.bank+"\n"+newAccount.iban])
precondition(bankSheet.rows[1].last == "غير مسجل\nغير مسجل")
try XLSXWriter.validate(bankSheet)
let bankXML = XLSXWriter.worksheet(bankSheet)
precondition(bankXML.contains(oldAccount.iban) && bankXML.contains(newAccount.iban) && bankXML.contains("orientation=\"portrait\""))

let first = Snapshot(name:"اسم أول", key:"a", jobNumber:"", unified:"123", printedJob:"", printedUnified:"00123")
let sharedRows = duplicateNumbers([first,first,
    Snapshot(name:"اسم ثان", key:"b", jobNumber:"", unified:"123", printedJob:"", printedUnified:"١٢٣"),
    Snapshot(name:"اسم ثالث", key:"c", jobNumber:"123", unified:"", printedJob:"123", printedUnified:""),
    Snapshot(name:"اسم رابع", key:"d", jobNumber:"123", unified:"", printedJob:"123", printedUnified:"")])
precondition(duplicateNumbers([first,first]).isEmpty)
precondition(sharedRows.count == 2 && sharedRows.allSatisfy { $0.shared?.names.count == 2 })
let sharedCheck = AuditCheck(id:"ids", title:"تكرار", subtitle:"", ok:false, rows:sharedRows)
let sharedSheet = AuditExport.checkSheet(sharedCheck, month:"شباط")
try XLSXWriter.validate(sharedSheet)
precondition(!sharedSheet.landscape && sharedSheet.rows.count == 2 && !sharedSheet.showTotal)
let unifiedRow = sharedSheet.rows.first { $0[1]=="الرقم الموحد" }!
precondition(unifiedRow[2].contains("00123") && unifiedRow[2].contains("١٢٣"))
precondition(unifiedRow[3]=="2" && unifiedRow[4]=="اسم أول\nاسم ثان")
precondition(XLSXWriter.worksheet(sharedSheet).contains("00123"))

// Previous imports stored the count only in the original columns. Its allowance is a different field.
var profileColumns = SalaryReviewProfile.Columns()
let priorProfile = SalaryReviewProfile(details: [:], raw: .init(
    headers: ["الأطفال", "عدد الأطفال", "الحالة الاجتماعية", "الزوجية", "اسم الشهدة", "الشهادة"],
    values: ["30,000", "٠", "أعزب", "0", "دبلوم", "20000"]), columns: &profileColumns)
let currentProfile = SalaryReviewProfile(details: ["عدد الاطفال": "٢", "الحالة الزوجية": "متزوج", "الزوجية": "٥٠٬٠٠٠",
                                                   "اسم الشهادة": "بكالوريوس", "الشهادة": "٢٠٬٠٠٠"],
                                         raw: nil, columns: &profileColumns)
let childrenChanges = currentProfile.changes(from: priorProfile, kind: .children)
precondition(childrenChanges == [.init(label: "عدد الأطفال", before: Money.format(0), after: Money.format(2))])
let marriageChanges = currentProfile.changes(from: priorProfile, kind: .marital)
precondition(marriageChanges.count == 2 && marriageChanges[0].before == "أعزب" && marriageChanges[1].after == Money.format(50000))
precondition(currentProfile.changes(from: priorProfile, kind: .education) == [.init(label: "اسم الشهادة", before: "دبلوم", after: "بكالوريوس")])
let equivalent = SalaryReviewProfile(details: ["اسم الشهادة": "بكالوريُوس", "عدد الاطفال": "2.0", "الزوجية": "50,000"],
                                    raw: nil, columns: &profileColumns)
precondition(SalaryChangeKind.profileKinds.allSatisfy { equivalent.changes(from: currentProfile, kind: $0).isEmpty })
let noCount = SalaryReviewProfile(details: [:], raw: .init(headers: ["الشهادة", "الاطفال", "الزوجية"],
                                                          values: ["30000", "15000", ""]), columns: &profileColumns)
precondition(noCount.changes(from: priorProfile, kind: .children).isEmpty)
precondition(noCount.changes(from: priorProfile, kind: .marital).isEmpty)
precondition(noCount.changes(from: priorProfile, kind: .education).first?.after == Money.format(30000))
let profileRow = SalaryChange(id: 1, key: "test", name: "منتسب تجريبي", rank: "", workplace: "",
                              before: 100, after: 100, reasons: [], fieldChanges: marriageChanges)
let profileSheet = AuditExport.salarySheet(.marital, [profileRow], from: "أيلول", to: "تشرين الأول")
precondition(profileSheet.rows.count == 2 && !profileSheet.showTotal && profileSheet.columns.suffix(2).map(\.title) == ["السابق · أيلول", "الجديد · تشرين الأول"])
precondition(Array(profileSheet.rows[0].suffix(2)) == ["أعزب", "متزوج"])
try XLSXWriter.validate(profileSheet)
print("Payroll family and qualification comparison and report tests passed")

let checkRow = AuditRow(id: 0, name: "منتسب تجريبي", detail: "الحساب", amount: -100,
                        comparison: .init(label: "صافي الراتب", before: "600", after: "500"))
let checkSheet = AuditExport.sheet(title: "حساب الصافي", rows: [checkRow], amountTitle: "الفرق", checkID: "calc")
precondition(checkSheet.auditLayout && Array(checkSheet.rows[0][3...4]) == ["600", "500"] && checkSheet.amounts == [-100])
let deduction = DeductionChange(id: 0, person: "شخص", name: "اسم تجريبي", entity: "جهة", note: "001",
                                before: 400, after: 0, kind: .stopped)
let stoppedSheet = AuditExport.deductionSheet(.stopped, [deduction], from: "أيلول", to: "تشرين الأول")
try XLSXWriter.validate(stoppedSheet)
precondition(stoppedSheet.workbookNumbers[4] == [400] && stoppedSheet.workbookNumbers[5] == [0])
precondition(stoppedSheet.rows[0][3] == "001" && stoppedSheet.amounts == [-400])
precondition(XLSXWriter.worksheet(stoppedSheet).contains("s=\"28\"><v>400</v>"))

// The roster uses independent Excel widths per month; only wrapped text should grow a row.
let rosterHeadings = ["ت","الرتبة","الاسم الكامل","الراتب الاسمي","مبلغ ١٢٪","مبلغ ٥٪","مبلغ ١٧٪"]
let rosterColumns = rosterHeadings.enumerated().map { ReportSheet.Column(title:$0.element,width:14,kind:$0.offset == 0 ? .serial : .text) }
let rosterRows = [["1","عقود","اسم تجريبي","500,000","60,000","25,000","85,000"],
                  ["2","عقود",String(repeating:"اسم طويل تجريبي ",count:12),"10,500,000.75","1,260,000.09","525,000","1,785,000.09"]]
let roster = ReportSheet(header:"تجربة",title:"ضمان العقود",columns:rosterColumns,rows:rosterRows,amounts:[0,0],
                         showTotal:false,auditLayout:true,deductionList:true,workbookNumbers:[6:[85000,1785000.09]],contractRoster:true)
try XLSXWriter.validate(roster)
let rosterXML = try XMLDocument(xmlString:XLSXWriter.worksheet(roster),options:[])
func metric(_ xpath:String) throws -> Double {
    let matches=try rosterXML.nodes(forXPath:xpath)
    return Double(matches.first?.stringValue ?? "") ?? -1
}
let shortRow=try metric("//*[local-name()='row'][@r='4']/@ht")
let longRow=try metric("//*[local-name()='row'][@r='5']/@ht")
let nameWidth=try metric("//*[local-name()='col'][@min='3']/@width")
let rankWidth=try metric("//*[local-name()='col'][@min='2']/@width")
precondition(shortRow >= 16 && longRow > shortRow && nameWidth == 48 && rankWidth < nameWidth)
