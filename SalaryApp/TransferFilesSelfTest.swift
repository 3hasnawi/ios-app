#if targetEnvironment(simulator)
import Foundation
import SwiftData
import ZIPFoundation
import PDFKit
import UIKit
import CryptoKit
import CoreText

/// يتحقق من صيغة الملف وقواعد التصنيف باستخدام حسابات وهمية فقط.
@MainActor enum TransferFilesSelfTest {
    struct Failure: LocalizedError { let errorDescription: String? }
    private static func agencyLayoutChecks() throws {
        let month = "تشرين الثاني 2026"
        let bank = ReportRow(id: 1, name: "منتسب تجريبي", rank: "رقيب", workplace: "", amount: 80, note: "ملف ٢", entity: "مصرف تجريبي")
        let directorate = ReportRow(id: 2, name: "منتسب تجريبي", rank: "رقيب", workplace: "", amount: 120, note: "ملف ١", entity: "مديرية تنفيذ تجريبية")
        func make(_ rows: [ReportRow]) -> ReportSheet {
            let group = ReportGroup(kind: .deductions, month: month, title: rows[0].entity, count: rows.count, total: rows.reduce(0) { $0 + $1.amount }, byEntity: false)
            return .make(group: group, rows: rows)
        }
        let mixed = make([bank, directorate])
        let list = make(Array(repeating: bank, count: 1005))
        let layout = try EntityDeductionPDF.prepare(list)
        let final = try EntityDeductionPDF.pageRanges([25, 25, 25, 15], room: 80, totalHeight: 0, embeddedTotal: true)
        let separate = try EntityDeductionPDF.pageRanges([25, 25, 25], room: 80, totalHeight: 15)
        guard make([directorate]).rows[0].last == directorate.note, mixed.total == 200,
              mixed.rows[0].last == "", mixed.rows[1].last == directorate.note, mixed.columns.count == 6,
              list.columns.count == 4, !list.executionSummary, list.rows[1004][0] == "1005",
              layout.pages.flatMap({ $0 }) == Array(0..<1005), final == [0..<2, 2..<4], separate == [0..<2, 2..<3] else {
            throw Failure(errorDescription: "agency columns, numbering or pagination")
        }
    }

    static func historicalContractSuggestions() throws {
        let month="أيلول ٢٠٢٦"
        let high=ContractGuaranteeRow(name:"ب",rank:"عقود",nominal:1000,withheld:100,workplace:"س")
        let low=ContractGuaranteeRow(name:"أ",rank:"عقود",nominal:1000,withheld:50,workplace:"س")
        let people=[low,high]
        for delta:Decimal in [-0.24,0.24,-200] {
            let draft=try ContractSettlement.edit(people,previous:nil,actual:390+delta,person:nil,revised:nil)
            guard let offer=draft.suggestion(month:month,people:people),let first=offer.lines.first,first.person==low,first.before==170,
                  first.after==max(50,170+delta),draft.entries.isEmpty,draft.approvedRows==nil,
                  draft.suggestion(month:"تشرين الأول ٢٠٢٦",people:people)==offer else { throw Failure(errorDescription:"historical proposal") }
            let next=try draft.accepting(offer,month:month,people:people)
            guard next.actual-next.namesTotal==offer.remaining else { throw Failure(errorDescription:"proposal remainder") }
            guard offer.remaining==0, next.approvedRows != nil, offer.lines.count==(delta == -200 ? 2 : 1)
            else { throw Failure(errorDescription:"proposal approval") }
        }
        let fractional=[25.91,25.91,25.5].enumerated().map { i, amount in
            ContractGuaranteeRow(name:"اسم "+String(i),rank:"عقود",nominal:1000,withheld:amount,workplace:"")
        }
        let splitDraft=try ContractSettlement.edit(fractional,previous:nil,actual:437.5,person:nil,revised:nil)
        guard let split=splitDraft.suggestion(month:month,people:fractional), split.lines.count==2,
              split.lines.allSatisfy({ $0.after==146 }), try splitDraft.accepting(split,month:month,people:fractional).namesTotal==437.5
        else { throw Failure(errorDescription:"fractional subset reconciliation") }
        var october=BankStatementSummary(month:"تشرين الأول ٢٠٢٦")
        october.payrollCount=2;october.contractPeople=people
        let manual=try ContractSettlement.chooseSource(people,previous:nil,amount:389.76,fromLetter:false)
        guard let offer=manual.suggestion(month:october.month,people:people) else { throw Failure(errorDescription:"manual October suggestion") }
        let accepted=try manual.accepting(offer,month:october.month,people:people)
        var book=[october.month:accepted]
        try ContractBankMonth.update(&book,bank:october,amounts:[202610:400])
        guard book[october.month]==accepted else { throw Failure(errorDescription:"manual source overwritten") }
        let letter=try ContractSettlement.chooseSource(people,previous:accepted,amount:400,fromLetter:true)
        let switched=try ContractBankMonth.resolve(october,amounts:[202610:400],previous:letter)
        guard switched.linked,switched.transferred==400,switched.record?.approvedRows==nil,
              try ContractBankMonth.resolve(october,amounts:[:],previous:accepted).linked==false else { throw Failure(errorDescription:"source selection") }
        let duplicate=try ContractSettlement.edit([high,high],previous:nil,actual:441,person:nil,revised:nil)
        guard duplicate.suggestion(month:month,people:[high,high])==nil else { throw Failure(errorDescription:"ambiguous proposal") }
    }
    static func contractGuarantee() async throws -> String {
        let schema = Schema([PayrollMonth.self, Employee.self, Deduction.self, StaffMember.self, ExecutionAccount.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let month = "تشرين الثاني ٢٠٢٦ · ضمان تجريبي"
        for (index,rank) in ["عقود", "عقود", "عقد"].enumerated() {
            context.insert(Employee(month: month, name: "اسم اختباري", rank: rank, workplace: String(index), netSalary: 0,
                details: ["الاسمي": "10001", "التوقيفات التقاعدية": "200"]))
        }
        context.insert(Employee(month: "ناقص", name: "اسم ثانٍ", rank: "عقود", workplace: "", netSalary: nil))
        try context.save()
        let engine = BankStatementEngine(modelContainer: container)
        let bank = try await engine.summary(month: month, includingContractPeople: true)
        let sheet = bank.contractGuaranteeSheet(header: "قسم الحسابات")
        guard bank.contractPeople.count == 2, sheet.workbookNumbers[3]?[0] == 1200.12,
              sheet.workbookNumbers[4]?[0] == 200, sheet.workbookNumbers[5]?[0] == 1400.12,
              sheet.workbookNumbers[5]?[2] == 2800.24, sheet.workbookNumbers[5]?[3] == 2801,
              sheet.workbookNumbers[5]?.last == 0.76 else { throw Failure(errorDescription: "contract roster or bank rounding: people=\(bank.contractPeople.count) numbers=\(sheet.workbookNumbers)") }
        let missing = try await engine.summary(month: "ناقص", includingContractPeople: true)
        guard missing.contractPeople.isEmpty,missing.contractGuaranteeSheet(header: "").workbookNumbers[5]?.first == 0 else { throw Failure(errorDescription: "missing source matched") }
        guard ContractSettlementEditor.value("١٥١٬٠٠٠٫٢٤") == Decimal(string: "151000.24"),
              ContractSettlementEditor.value("151,00.24") == nil else { throw Failure(errorDescription: "settlement amount input") }
        let personal = try ContractSettlement.edit(bank.contractPeople,previous:nil,actual:2800,person:bank.contractPeople[0],revised:1400)
        let settled = try ContractSettlement.edit(bank.contractPeople,previous:personal,actual:2800,person:nil,revised:nil)
        let read = try ContractSettlement.decode(JSONEncoder().encode([month:settled]))
        let adjusted = bank.contractGuaranteeSheet(header:"قسم الحسابات",settlement:read[month])
        let summary = bank.contractGuaranteeSheet(header:"قسم الحسابات",settlement:read[month],includeNames:false)
        guard summary.rows == Array(adjusted.rows.dropFirst(bank.contractPeople.count)) else {
            throw Failure(errorDescription:"contract summary contains roster rows or lost reconciliation details")
        }
        guard settled.general == Decimal(string:"-0.12"), read[month] == settled, settled.net == 2800,
              adjusted.workbookNumbers[7]?.last == -0.12, bank.contractContribution == 2801,
              !settled.current(missing.contractPeople) else { throw Failure(errorDescription:"independent settlements") }
        guard !settled.canApprove else { throw Failure(errorDescription:"unallocated balance approved") }
        try historicalContractSuggestions()
        let allocated = try ContractSettlement.edit(bank.contractPeople,previous:settled,actual:2800,person:bank.contractPeople[1],revised:1400,allocateGeneral:true)
        let period=MonthName.sortKey(month)
        let line=TransferBookCoverage.Line(id:"contracts",title:"ضمان العقود",expected:3000,deferred:2800,books:["ضمان العقود"])
        var approval=MonthlyTransferApproval(id:UUID(),period:period,month:month,approvedAt:1,required:3000,
            rows:[line],warnings:[],payer:"",payerAccount:"",entries:[],tax:nil,files:[])
        let amounts=ContractBankMonth.approvedAmounts([approval])
        let useBook=try ContractSettlement.chooseSource(bank.contractPeople,previous:allocated,amount:2800,fromLetter:true)
        let linked=try ContractBankMonth.resolve(bank,amounts:amounts,previous:useBook)
        approval.cancelledAt=2
        let cancelled=try ContractBankMonth.resolve(bank,amounts:ContractBankMonth.approvedAmounts([approval]),previous:linked.record)
        let manual=try ContractSettlement.settle(bank.contractPeople,previous:settled,actual:2800,person:bank.contractPeople[1],
            revised:1400,allocate:false,approveWhenMatched:true)
        guard linked.record?.approvedRows?.count==2,linked.transferred==2800,cancelled.transferred==nil,
              manual.approvedRows?.count==2,ContractBankMonth.usesBank("تشرين الأول ٢٠٢٦") else {
            throw Failure(errorDescription:"approved transfer letter and historical settlement")
        }
        let approved = try allocated.approved(for:bank.contractPeople)
        let restored = try ContractSettlement.decode(JSONEncoder().encode([month:approved]))
        guard let record=restored[month], record.approvedRows?.count==2 else { throw Failure(errorDescription:"approved archive") }
        let final = try record.approvedSheet(header:"قسم الحسابات",month:month)
        guard final.columns.count==7,final.columns[3].title=="الراتب الاسمي", final.rows.count==3, final.rows.last?[2]=="المجموع الكلي", final.workbookNumbers[3]==[10001,10001,20002],final.workbookNumbers[4]==[1200,1200,2400],
              final.workbookNumbers[5]==[200,200,400],final.workbookNumbers[6]==[1400,1400,2800] else {
            throw Failure(errorDescription:"approved names-only list")
        }
        var previousEdition=record
        previousEdition.approvedRows=record.approvedRows?.map { .init(name:$0.name,rank:$0.rank,amount:$0.amount,withheld:$0.withheld) }
        let ambiguous=try previousEdition.approvedSheet(header:"",month:month)
        guard ambiguous.rows.allSatisfy({ $0[3]=="—" }) else { throw Failure(errorDescription:"ambiguous archived salary") }
        var legacy=record
        legacy.approvedRows=record.approvedRows?.map { .init(name:$0.name,rank:$0.rank,amount:$0.amount) }
        let unknown=try legacy.approvedSheet(header:"",month:month)
        guard unknown.rows.allSatisfy({ $0[3]=="—" && $0[4]=="—" && $0[5]=="—" && $0[6] != "—" }) else { throw Failure(errorDescription:"legacy frozen total") }
        let pdf = try await ReportFiles.table(name: "ضمان تجريبي", format: .pdf) { final }
        let excel = try await ReportFiles.table(name: "ضمان تجريبي", format: .excel) { final }
        guard let doc = PDFDocument(url: pdf), doc.pageCount == 1, let text = doc.page(at: 0)?.string,
              !text.isEmpty else { throw Failure(errorDescription: "contract PDF") }
        let archive = try Archive(url: excel, accessMode: .read)
        guard let entry = archive["xl/worksheets/sheet1.xml"] else { throw Failure(errorDescription: "contract workbook") }
        var bytes = Data()
        _ = try archive.extract(entry) { bytes.append($0) }
        let xml = String(decoding: bytes, as: UTF8.self)
        guard xml.contains("<v>1400</v>"), !xml.contains("التسوية"), !xml.contains("الفرق"), !xml.contains("<v>-0.24</v>") else { throw Failure(errorDescription: "contract Excel numeric cells") }
        let annual=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".xlsx")
        defer { try? FileManager.default.removeItem(at:annual) }
        let sheets=(1...12).reversed().map { n in
            let roster=ReportSheet(header:"اختبار",title:"رواتب العقود",columns:["الاسم الكامل","الراتب الاسمي","تقاعد 5 % "].map { .init(title:$0,width:20,kind:.text) },
                                   rows:[["عقد تجريبي "+String(n),String(n*1000),"50"],["بلا مبالغ","",""],["توقيف صفري","","0"]],amounts:[0,0,0],showTotal:false)
            return (name:String(n),sheet:roster)
        }
        try XLSXWriter.writeWorkbook(sheets,to:annual)
        var history=ContractArchive()
        for year in [2024,2025] {
            let data=try ContractWorkbook.read(annual,year:year)
            try history.importYear(data,settlements:[month:approved])
        }
        try XLSXWriter.writeWorkbook(Array(sheets.prefix(2)),to:annual)
        let opening=try ContractWorkbook.read(annual,year:2023)
        try history.importYear(opening,settlements:[:])
        try XLSXWriter.writeWorkbook(Array(sheets.prefix(1)),to:annual)
        guard (try? ContractWorkbook.read(annual,year:2023))==nil else { throw Failure(errorDescription:"incomplete opening year") }
        let restoredHistory=try ContractArchive.decode(JSONEncoder().encode(history))
        guard restoredHistory.sources.count==26,restoredHistory.sources["تشرين الثاني 2023"]?.first?.nominal==11000,restoredHistory.sources["كانون الأول 2023"]?.first?.nominal==12000,restoredHistory.sources.values.allSatisfy({ $0.count==1 }),restoredHistory.sources["كانون الثاني 2024"]?.first?.nominal==1000,
              restoredHistory.approvals[month]?.first?.approvedRows==approved.approvedRows else { throw Failure(errorDescription:"annual contract archive") }
        let calendar=(1...12).reversed().map { number in (name:DeductionCalendar.months[number-1]+" 2025",record:approved) }
        let annualSheets=try ContractYearFiles.sheets(calendar,header:"قسم الحسابات")
        guard annualSheets.map(\.name)==DeductionCalendar.months,annualSheets.allSatisfy({ $0.sheet.columns.count==7 }) else {
            throw Failure(errorDescription:"annual contract month sequence")
        }
        let yearPDF=try await ContractYearFiles.file(annualSheets,title:"سنة تجريبية",format:.pdf)
        let yearExcel=try await ContractYearFiles.file(annualSheets,title:"سنة تجريبية",format:.excel)
        guard PDFDocument(url:yearPDF)?.pageCount==12,
              try Archive(url:yearExcel,accessMode:.read)["xl/worksheets/sheet12.xml"] != nil else { throw Failure(errorDescription:"annual contract files") }
        let records=calendar+[(name:"كانون الثاني 2024",record:approved)]
        for year:Int? in [2025,nil] {
            let sheet=try ContractStatistics.sheet(records,year:year,header:"قسم الحسابات",sources:[:])
            guard sheet.landscape,sheet.rows.count==13,sheet.workbookNumbers[4]?[12]==33600,
                  year==nil ? (sheet.comparisonYears==[2024,2025] && sheet.rows[1][1]=="—") :
                    (sheet.workbookNumbers[2]?[0]==2400 && sheet.workbookNumbers[3]?[0]==400)
            else { throw Failure(errorDescription:"contract statistics amounts") }
            let url=try await ReportFiles.table(name:"إحصائية تجريبية",format:.pdf) { sheet }
            guard let pdf=PDFDocument(url:url),pdf.pageCount==1,let bounds=pdf.page(at:0)?.bounds(for:.mediaBox),
                  bounds.width>bounds.height else { throw Failure(errorDescription:"contract statistics landscape") }
            let excel=try await ReportFiles.table(name:"إحصائية تجريبية",format:.excel) { sheet }
            guard try Archive(url:excel,accessMode:.read)["xl/worksheets/sheet1.xml"] != nil else { throw Failure(errorDescription:"contract statistics Excel") }
        }
        return "contractGuarantee=ok people=2 share=2400.24 withholding=400 bank=2801 difference=0.76 pdf=ok excel=ok statistics=ok opening2023=ok"
    }

    private static func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(errorDescription: message) } }

    private static func checkBankStatements() async throws {
        do {
            _ = try TransferHeaderFont.make(data: Data("invalid".utf8), style: .bold, size: 18)
            throw Failure(errorDescription: "invalid header font accepted")
        } catch is Failure { throw Failure(errorDescription: "invalid header font accepted") }
        catch { }
        try check(BankReconciliation.previousMonthKey("تشرين الاول 2026") == 202609, "reconciliation previous calendar month")
        try check(BankReconciliation.previousMonthKey("كانون الثاني 2026") == 202512, "reconciliation previous year")
        let baghdadMidnight = Date(timeIntervalSince1970: 1_798_750_800) // ٢٠٢٦/١٢/٣١ الساعة ٢١ بتوقيت غرينتش
        try check(BankReconciliation.displayDate(baghdadMidnight) == Num.digits("2027/01/01"), "full bank date at Baghdad midnight")
        try check(BankReconciliation.inputAmount("١2۳") == 123 && BankReconciliation.inputAmount("") == 0, "reconciliation editing and clearing")
        try check(BankReconciliation.inputAmount(String(BankReconciliation.maximumAmount)) == BankReconciliation.maximumAmount &&
                  BankReconciliation.inputAmount(String(BankReconciliation.maximumAmount + 1)) == nil &&
                  BankReconciliation.inputAmount("-12") == nil, "reconciliation input boundaries")
        let date = Date(timeIntervalSince1970: 1_790_899_200)
        let laterDate = date.addingTimeInterval(86_400)
        var statement = BankReconciliation.Period(month: "تشرين الاول 2026", start: date, end: laterDate)
        let incoming = BankReconciliation.Movement(date: date, description: "تمويل تجريبي", amount: 1_000_000, direction: .credit, sourceID: "funding", isFunding: true)
        let outgoing = BankReconciliation.Movement(date: laterDate, description: "تحويل تجريبي", amount: 1_000_000, direction: .debit, sourceID: "group:example")
        statement.movements = [outgoing, incoming]
        let calculated = try BankReconciliation.calculate(statement)
        try check(calculated.funding == 1_000_000 && calculated.credits == 1_000_000 && calculated.debits == 1_000_000 && calculated.balance == 0 && calculated.lines.first?.balance == 1_000_000, "bank reconciliation running balance")
        var sameDay = statement
        var second = outgoing; second.id = UUID(); second.description = "حركة ثانية وهمية"; second.sourceID = "second"; second.amount = 20
        sameDay.movements.append(second)
        let reordered = try BankReconciliation.reorder(sameDay, sourceID: second.id, targetID: outgoing.id)
        let reorderedTotals = try BankReconciliation.calculate(reordered)
        try check(reorderedTotals.lines.map(\.movement.id) == [incoming.id, second.id, outgoing.id] && reorderedTotals.balance == -20 && sameDay.movements.last?.id == second.id, "reordering changes only same-day order")
        do { _ = try BankReconciliation.reorder(sameDay, sourceID: second.id, targetID: incoming.id); throw Failure(errorDescription: "different-day reorder accepted") }
        catch BankReconciliation.Failure.differentDay { }
        var lockedOrder = sameDay; lockedOrder.confirmedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        do { _ = try BankReconciliation.reorder(lockedOrder, sourceID: second.id, targetID: outgoing.id); throw Failure(errorDescription: "locked reorder accepted") }
        catch BankReconciliation.Failure.locked { }
        var duplicate = statement
        duplicate.movements.append(outgoing)
        do { _ = try BankReconciliation.calculate(duplicate); throw Failure(errorDescription: "duplicate movement accepted") }
        catch is Failure { throw Failure(errorDescription: "duplicate movement accepted") } catch { }
        var duplicateSource = outgoing; duplicateSource.id = UUID()
        var sameSource = statement; sameSource.movements.append(duplicateSource)
        do { _ = try BankReconciliation.calculate(sameSource); throw Failure(errorDescription: "duplicate source accepted") }
        catch is Failure { throw Failure(errorDescription: "duplicate source accepted") } catch { }
        var overlap = statement
        var firstCovered = outgoing; firstCovered.sourceLineIDs = ["source-example"]
        var secondCovered = outgoing; secondCovered.id = UUID(); secondCovered.sourceID = "second-example"; secondCovered.sourceLineIDs = ["source-example"]
        overlap.movements = [incoming, firstCovered, secondCovered]
        do { _ = try BankReconciliation.calculate(overlap); throw Failure(errorDescription: "overlapping source lines accepted") }
        catch is Failure { throw Failure(errorDescription: "overlapping source lines accepted") } catch { }
        var edited = outgoing; edited.matched = true
        var editedMovement = edited; editedMovement.amount = 999_999
        try check(!BankReconciliation.replacing(edited, with: editedMovement).matched, "changed movement requires new reconciliation")
        var refundStatement = BankReconciliation.Period(month: "تشرين الاول 2026", start: date, end: laterDate)
        let refundCredit = BankReconciliation.Movement(date: date, description: "استرجاع تجريبي", amount: 500_000, direction: .credit, isRefund: true)
        let repayment = BankReconciliation.Movement(date: laterDate, description: "إعادة تجريبية", amount: 300_000, direction: .debit, refundOf: refundCredit.id)
        refundStatement.movements = [refundCredit, repayment]
        let refundTotals = try BankReconciliation.calculate(refundStatement)
        try check(refundTotals.balance == 200_000 && refundTotals.outstandingRefunds.first?.remaining == 200_000, "linked refund balance")
        var paidPeriod = statement
        var laterFunding = incoming
        laterFunding.date = laterDate
        var unlinkedRepayment = repayment
        unlinkedRepayment.refundOf = nil
        unlinkedRepayment.amount = refundCredit.amount
        paidPeriod.movements = [laterFunding, outgoing, refundCredit, unlinkedRepayment]
        let paid = try BankReconciliation.calculate(paidPeriod)
        try check(paid.fullyDisbursed && paid.canConfirm && !paid.outstandingRefunds.isEmpty && paidPeriod.movements.allSatisfy { !$0.matched }, "full disbursement includes unlinked refunds without altering checkmarks")
        paidPeriod.movements[3].amount -= 1
        let unpaid = try BankReconciliation.calculate(paidPeriod)
        try check(!unpaid.fullyDisbursed && !unpaid.canConfirm && unpaid.balance == 1, "one dinar remaining prevents automatic reconciliation")
        paidPeriod.movements[3].amount += 2
        let overdrawn = try BankReconciliation.calculate(paidPeriod)
        try check(!overdrawn.fullyDisbursed && !overdrawn.canConfirm && overdrawn.balance == -1, "one dinar overdrawn prevents automatic reconciliation")
        paidPeriod.movements = []
        let emptyPeriod = try BankReconciliation.calculate(paidPeriod)
        try check(!emptyPeriod.fullyDisbursed && !emptyPeriod.canConfirm, "empty zero-balance period cannot reconcile")
        var excessiveRefund = repayment; excessiveRefund.id = UUID(); excessiveRefund.amount = 200_001
        refundStatement.movements.append(excessiveRefund)
        do { _ = try BankReconciliation.calculate(refundStatement); throw Failure(errorDescription: "excess refund accepted") }
        catch is Failure { throw Failure(errorDescription: "excess refund accepted") } catch { }
        var reportedStatement = BankReconciliation.preparedSignatures(statement)
        reportedStatement.memberFirst = "اسم تجريبي أول"; reportedStatement.memberSecond = "اسم تجريبي ثان"
        reportedStatement.movements[1].description = "تمويل رواتب شهر ايلول"
        var lockedStatement = statement
        lockedStatement.confirmedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        lockedStatement.extra = ["futureNumber": .integer(9_007_199_254_740_993), "futureObject": .object(["value": .bool(true)])]
        lockedStatement.movements[0].extra = ["futureLabel": .string("قيمة وهمية")]
        let lockedBytes = try JSONEncoder().encode(BankReconciliation.Ledger(periods: [lockedStatement]))
        let lockedDecoded = try BankReconciliation.decode(lockedBytes)
        try check(lockedDecoded.periods == [lockedStatement], "confirmed reconciliation and unknown fields roundtrip")
        try BankReconciliation.checkLocked(before: [lockedStatement], after: [lockedStatement])
        var unlocked = lockedStatement; unlocked.confirmedAt = nil
        try BankReconciliation.checkLocked(before: [lockedStatement], after: [unlocked])
        var modifiedUnlock = unlocked; modifiedUnlock.openingBalance += 1
        do { try BankReconciliation.checkLocked(before: [lockedStatement], after: [modifiedUnlock]); throw Failure(errorDescription: "modified locked period accepted") }
        catch BankReconciliation.Failure.locked { }
        do { try BankReconciliation.checkLocked(before: [lockedStatement], after: []); throw Failure(errorDescription: "deleted locked period accepted") }
        catch BankReconciliation.Failure.locked { }
        let hugeValue = try JSONDecoder().decode(LedgerJSON.self, from: Data("9007199254740993".utf8))
        try check(hugeValue == .integer(9_007_199_254_740_993), "unknown integer retains precision")
        let hugeEncoded = try JSONEncoder().encode(hugeValue)
        try check(String(data: hugeEncoded, encoding: .utf8) == "9007199254740993", "unknown integer encodes exactly")
        let unknownFraction = try JSONDecoder().decode(LedgerJSON.self, from: Data("123456789.123456789".utf8))
        let fractionRoundTrip = try JSONDecoder().decode(LedgerJSON.self, from: JSONEncoder().encode(unknownFraction))
        try check(unknownFraction == fractionRoundTrip, "unknown decimal retains value")
        let reportedPDF = try await BankReconciliationPDF.make(reportedStatement, complete: true)
        defer { try? FileManager.default.removeItem(at: reportedPDF) }
        try check(PDFDocument(url: reportedPDF) != nil, "reconciliation PDF Arabic funding description")
        var customSignatures = BankReconciliation.preparedSignatures(statement)
        customSignatures.memberFirst = "اسم تجريبي أول"; customSignatures.firstRank = "رتبة تجريبية"
        customSignatures.firstPosition = "منصب تجريبي"; customSignatures.firstDate = "٢٠٢٦ / ٦"
        customSignatures.memberSecond = "اسم تجريبي ثان"; customSignatures.secondRank = "رتبة ثانية"
        customSignatures.secondPosition = "منصب ثان"; customSignatures.secondDate = "7 / 2026"
        let signaturesRoundTrip = try BankReconciliation.decode(JSONEncoder().encode(BankReconciliation.Ledger(periods: [customSignatures])))
        try check(signaturesRoundTrip.periods == [customSignatures], "reconciliation committee details survive backup")
        let issuedAt = BankReconciliation.dayCalendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        try check(BankReconciliation.signatureLines(customSignatures, first: true, issuedAt: issuedAt) == ["رتبة تجريبية", "اسم تجريبي أول", "منصب تجريبي", " / ١ / ٢٠٢٧"], "reconciliation uses the issue date even with a legacy saved signature date")
        let reconciliationSignaturePDF = try await BankReconciliationPDF.make(customSignatures, complete: true)
        defer { try? FileManager.default.removeItem(at: reconciliationSignaturePDF) }
        try check(PDFDocument(url: reconciliationSignaturePDF)?.pageCount == 1, "reconciliation custom signatures PDF")
        var wrappedSignatures = customSignatures
        wrappedSignatures.firstPosition = "مدير قسم تجريبي للتدقيق والرقابة والمتابعة"
        let wrappedSignaturePDF = try await BankReconciliationPDF.make(wrappedSignatures, complete: true)
        defer { try? FileManager.default.removeItem(at: wrappedSignaturePDF) }
        try check(PDFDocument(url: wrappedSignaturePDF)?.pageCount == 1, "reconciliation long signature wraps")
        try check(BankReconciliationPDF.matchesDate("٢٠٢٦/١٠/٢٧", expected: "27/10/2026"), "reconciliation date extraction accepts reversed components")
        try check(!BankReconciliationPDF.matchesDate("٢٠٢٦/١١/٢٧", expected: "27/10/2026"), "reconciliation date extraction rejects changed dates")
        try check(BankReconciliationPDF.matchesDate("٢٠٢٦/١٠/", expected: "/ ١٠ / ٢٠٢٦"), "signature date extraction")
        try check(BankReconciliationPDF.trimAdjacentPlaceholder("—تمويلتجريبي", expected: "تمويلتجريبي") == "تمويلتجريبي", "reconciliation adjacent empty-cell marker")
        try check(BankReconciliationPDF.trimAdjacentPlaceholder("نص—آخر", expected: "نصآخر") == "نص—آخر", "reconciliation preserves interior characters")
        try check(BankReconciliationPDF.trimAdjacentPlaceholder("نص—", expected: "نص—") == "نص—", "reconciliation preserves intentional dash")
        try check(BankReconciliationPDF.matchesDescription("2026تمويلرواتبشهرايلول", expected: "تمويلرواتبشهرايلول2026"), "reconciliation mixed-direction description")
        try check(!BankReconciliationPDF.matchesDescription("2025تمويلرواتبشهرايلول", expected: "تمويلرواتبشهرايلول2026"), "reconciliation description rejects changed year")
        try check(!BankReconciliationPDF.matchesDescription("2026تمويلرواتبشهرتشرين", expected: "تمويلرواتبشهرايلول2026"), "reconciliation description rejects changed text")
        var mixedStatement = statement
        mixedStatement.movements[1].description = "تمويل رواتب شهر ايلول 2026"
        let mixedStatementPDF = try await BankReconciliationPDF.make(mixedStatement)
        defer { try? FileManager.default.removeItem(at: mixedStatementPDF) }
        try check(PDFDocument(url: mixedStatementPDF) != nil, "reconciliation PDF mixed Arabic and year")
        let fictionalAccount = BankReconciliation.AccountDetails(name: "حساب تجريبي", branch: "فرع تجريبي", localAccount: "123456789", iban: "IQ00TEST123456789012345")
        try check(!fictionalAccount.isIncomplete && BankReconciliation.AccountDetails().isIncomplete, "reconciliation account completeness")
        let accountStatementPDF = try await BankReconciliationPDF.make(statement, complete: true, account: fictionalAccount)
        defer { try? FileManager.default.removeItem(at: accountStatementPDF) }
        try check(PDFDocument(url: accountStatementPDF)?.pageCount == 1, "reconciliation fictional account details PDF")
        var oversizedAccount = fictionalAccount
        oversizedAccount.iban = String(repeating: "A", count: 150)
        do { _ = try await BankReconciliationPDF.make(statement, complete: true, account: oversizedAccount); throw Failure(errorDescription: "oversized account accepted") }
        catch is Failure { throw Failure(errorDescription: "oversized account accepted") } catch { }
        let statementPDF = try await BankReconciliationPDF.make(statement)
        defer { try? FileManager.default.removeItem(at: statementPDF) }
        let statementDocument = PDFDocument(url: statementPDF)
        let paper = statementDocument?.page(at: 0)?.bounds(for: .mediaBox)
        try check(statementDocument?.pageCount == 1 && paper?.width == 595 && paper?.height == 842, "reconciliation PDF A4 portrait")
        let statementTitle = statementDocument?.page(at: 0)?.selection(for: CGRect(x: 167.5, y: 842 - 45, width: 260, height: 20))?.string ?? ""
        try check(!statementTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "reconciliation PDF title")
        var compactStatement = statement
        compactStatement.movements = (1...22).map { index in
            BankReconciliation.Movement(date: date, description: "حركة تجريبية \(index)", amount: Int64(index) * 1000, direction: .credit)
        }
        let compactStatementPDF = try await BankReconciliationPDF.make(compactStatement)
        defer { try? FileManager.default.removeItem(at: compactStatementPDF) }
        try check(PDFDocument(url: compactStatementPDF)?.pageCount == 1, "22 short bank movements fit with signatures")
        var compactLargeStatement = compactStatement
        compactLargeStatement.movements = (1...26).map { index in
            BankReconciliation.Movement(date: date, description: "حركة \(index)", amount: 1_000_000, direction: .credit)
        }
        let compactLargePDF = try await BankReconciliationPDF.make(compactLargeStatement)
        defer { try? FileManager.default.removeItem(at: compactLargePDF) }
        try check(PDFDocument(url: compactLargePDF) != nil, "26 measured movement rows are exported and verified")
        var tallerCompactStatement = compactLargeStatement
        tallerCompactStatement.movements = (1...40).map { index in
            BankReconciliation.Movement(date: date, description: "حركة \(index)", amount: 1_000_000, direction: .credit)
        }
        let tallerCompactPDF = try await BankReconciliationPDF.make(tallerCompactStatement)
        defer { try? FileManager.default.removeItem(at: tallerCompactPDF) }
        try check((PDFDocument(url: tallerCompactPDF)?.pageCount ?? 0) > 1, "reconciliation paginates 40 short movements with legible rows")
        var longStatement = statement
        longStatement.movements = (1...60).map { index in
            BankReconciliation.Movement(date: date, description: "حركة وهمية \(index)", amount: Int64(index), direction: .credit)
        }
        let longStatementPDF = try await BankReconciliationPDF.make(longStatement)
        defer { try? FileManager.default.removeItem(at: longStatementPDF) }
        guard let longPDF = PDFDocument(url: longStatementPDF), longPDF.pageCount > 1 else { throw Failure(errorDescription: "missing continuation pages") }
        for index in 0..<longPDF.pageCount {
            guard let follow = longPDF.page(at: index) else { throw Failure(errorDescription: "missing statement page") }
            let footer = follow.selection(for: CGRect(x: 240, y: 2, width: 115, height: 18))?.string ?? ""
            let numbers = footer.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
            try check(numbers.sorted() == [String(index + 1), String(longPDF.pageCount)].sorted(), "page counter and total at bottom center")
            let department = follow.selection(for: CGRect(x: 360, y: 2, width: 205, height: 18))?.string ?? ""
            let footerWords = ArabicText.normalize(department.precomposedStringWithCompatibilityMapping).filter { !$0.isWhitespace && !$0.isPunctuation }
            let expectedWords = ArabicText.normalize("قيادة شرطة محافظة الانبار قسم الحسابات").filter { !$0.isWhitespace }
            try check(department.contains("/") && TransferAnbarTablePDF.matchesExtractedCell(footerWords, expected: expectedWords), "department in the right footer of every page")
            guard index > 0 else { continue }
            let topLeft = follow.selection(for: CGRect(x: 30, y: 842 - 41, width: 135, height: 20))?.string ?? ""
            try check(topLeft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "old continuation counter removed")
            let topRight = follow.selection(for: CGRect(x: 380, y: 842 - 42, width: 182, height: 21))?.string ?? ""
            try check(!topRight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "repeat organization letterhead on continuation")
        }
        let ledger = BankReconciliation.Ledger(periods: [statement])
        let reconciliationLedger = try BankReconciliation.decode(JSONEncoder().encode(ledger))
        try check(reconciliationLedger.periods == [statement], "bank reconciliation storage roundtrip")
    }

    static func run() async throws -> String {
        try await checkBankStatements()
        let issuanceNames = TransferIssuance.bookNames
        try check(issuanceNames.count == 11 && Set(issuanceNames).count == 11 &&
                  issuanceNames.contains(TransferCategory.rafidain.title) && issuanceNames.contains(TransferCategory.otherBanks.title), "issuance names match transfer groups")
        var customization = TransferLetterCustomizationStore()
        customization.applyToAll(.init(header: "ترويسة عامة", footer: "هامش عام"))
        customization.apply(.init(header: "ترويسة خاصة", committeeFirst: "عضو وهمي"), to: "food_company")
        try check(customization.effective(for: "food_company").header == "ترويسة خاصة" && customization.effective(for: "food_company").footer == "هامش عام", "individual customization inheritance")
        try check(customization.effective(for: "cash_salary").header == "ترويسة عامة", "common customization inheritance")
        customization.applyToAll(.init(header: "ترويسة جديدة"))
        try check(customization.effective(for: "food_company").header == "ترويسة جديدة" && customization.effective(for: "food_company").committeeFirst == "عضو وهمي", "apply to all preserves unrelated fields")
        customization.apply(.init(signatureOffset: 25), to: "food_company")
        try check(customization.effective(for: "food_company").signatureOffset == 25 && customization.effective(for: "cash_salary").signatureOffset == nil, "individual signature position")
        customization.applyToAll(.init(signatureOffset: -10))
        try check(customization.effective(for: "food_company").signatureOffset == -10 && customization.effective(for: "cash_salary").signatureOffset == -10, "shared signature position replaces overrides")
        let savedCustomization = try JSONEncoder().encode(customization)
        try check(try JSONDecoder().decode(TransferLetterCustomizationStore.self, from: savedCustomization) == customization, "customization roundtrip")
        let outgoingDate = try TransferLetterCustomValues.outgoingDate("١١", sourceMonth: "تشرين الاول 2026", eastern: true)
        try check(outgoingDate == " / ١١ / ٢٠٢٦", "outgoing month and year")
        try check(try TransferLetterCustomValues.outgoingDate("", sourceMonth: "تشرين الاول 2026", eastern: true) == " / ١٠ / ٢٠٢٦", "automatic outgoing month")
        do {
            _ = try TransferLetterCustomValues.outgoingDate("13", sourceMonth: "تشرين الاول 2026", eastern: true)
            throw Failure(errorDescription: "invalid outgoing month accepted")
        } catch is Failure { throw Failure(errorDescription: "invalid outgoing month accepted") } catch { }
        let sharedDates = TransferWordGroupDraft.signatureCells(["عضو أول", "عضو ثان", "عضو ثالث"], date: outgoingDate, adaptivePDF: true)
        try check(sharedDates.count == 3 && sharedDates.prefix(2).allSatisfy { $0.hasSuffix(outgoingDate) } && sharedDates[2].hasSuffix(" / تشرين الثاني / ٢٠٢٦"), "third signature names the month")
        for month in 1...12 {
            let date = " / \(month) / 2026"
            for pdf in [false, true] {
                let cells = TransferWordGroupDraft.signatureCells(["أول", "ثان", "ثالث"], date: date, adaptivePDF: pdf)
                try check(cells.count == 3 && cells.prefix(2).allSatisfy { $0.hasSuffix(date) } && cells[2].hasSuffix(" / \(CustomTransferTemplate.committeeMonths[month - 1]) / 2026"), "blank day and month by signer")
            }
        }
        try check(TransferWordGroupDraft.referenceText(number: "١", date: outgoingDate, adaptivePDF: true).contains(outgoingDate), "reference date uses outgoing month")
        var monthSettings = TransferLetterCustomizationStore()
        monthSettings.apply(.init(outgoingMonth: "11"), to: "contracts")
        try check(monthSettings.effective(for: "contracts").outgoingMonth == "11" && monthSettings.effective(for: "tax_social").outgoingMonth == nil, "outgoing month scoped per letter")
        monthSettings.applyToAll(.init(outgoingMonth: "12"))
        try check(monthSettings.effective(for: "contracts").outgoingMonth == "12" && monthSettings.effective(for: "tax_social").outgoingMonth == "12", "outgoing month applied to all")
        let monthBackup = try JSONEncoder().encode(monthSettings)
        try check(try JSONDecoder().decode(TransferLetterCustomizationStore.self, from: monthBackup) == monthSettings, "outgoing month backup")
        let automaticDate = try TransferLetterCustomValues.signatureDate(nil, fallback: " / 10 / 2026", eastern: true)
        try check(automaticDate == " / ١٠ / ٢٠٢٦", "automatic signature date")
        try check(try TransferLetterCustomValues.signatureDate("٢٩/٢/٢٠٢٤", fallback: "", eastern: true) == "٢٩ / ٢ / ٢٠٢٤", "leap signature date")
        do {
            _ = try TransferLetterCustomValues.signatureDate("31/2/2026", fallback: "", eastern: false)
            throw Failure(errorDescription: "invalid signature date accepted")
        } catch is Failure { throw Failure(errorDescription: "invalid signature date accepted") } catch { }
        customization.apply(.init(bodyMonth: "تشرين الاول 2026", committeeDateFirst: "1/10/2026"), to: "food_company")
        try check(customization.effective(for: "food_company").committeeDateFirst == "1/10/2026", "individual signature date")
        customization.applyToAll(.init(bodyMonth: "ايلول 2026"))
        try check(customization.effective(for: "food_company").bodyMonth == "ايلول 2026" && customization.effective(for: "food_company").committeeDateFirst == "1/10/2026", "shared month preserves signature")
        let extended = try JSONEncoder().encode(customization)
        try check(try JSONDecoder().decode(TransferLetterCustomizationStore.self, from: extended) == customization, "extended customization backup")
        let originalIBAN = "IQ06TEST123000000000001", updatedIBAN = "IQ76TEST123000000000002"
        let accountCustomization = TransferLetterCustomization(beneficiaryAccount: updatedIBAN, beneficiarySource: "جهة وهمية", beneficiaryOriginal: originalIBAN, beneficiaryReference: originalIBAN)
        try check(try TransferLetterCustomValues.account(accountCustomization, bookID: "ramadi", source: "جهة وهمية", original: originalIBAN, reference: originalIBAN) == updatedIBAN, "letter account override")
        try check(try TransferLetterCustomValues.account(accountCustomization, bookID: "ramadi", source: "جهة وهمية", original: updatedIBAN, reference: originalIBAN) == updatedIBAN, "updated account accepted")
        do {
            _ = try TransferLetterCustomValues.account(accountCustomization, bookID: "ramadi", source: "جهة أخرى", original: originalIBAN, reference: originalIBAN)
            throw Failure(errorDescription: "changed entity accepted")
        } catch is Failure { throw Failure(errorDescription: "changed entity accepted") } catch { }
        do {
            _ = try TransferLetterCustomValues.account(accountCustomization, bookID: "ramadi", source: "جهة وهمية", original: originalIBAN, reference: updatedIBAN)
            throw Failure(errorDescription: "changed reference accepted")
        } catch is Failure { throw Failure(errorDescription: "changed reference accepted") } catch { }
        let legacyCustom = Data("{\"header\":\"ترويسة وهمية\"}".utf8)
        let decodedLegacy = try JSONDecoder().decode(TransferLetterCustomization.self, from: legacyCustom)
        try check(decodedLegacy.header == "ترويسة وهمية" && decodedLegacy.fixedNumber == nil && decodedLegacy.foodContractReference == nil, "legacy customization compatibility")
        customization.applyToAll(.init(fixedNumber: "رقم وهمي", foodContractReference: "عقد وهمي"))
        let effectiveWord = customization.effective(for: "food_company")
        try check(effectiveWord.fixedNumber == "رقم وهمي" && effectiveWord.foodContractReference == "عقد وهمي", "Word fixed references inherited")
        customization.apply(.init(fixedNumber: "قيمة مخالفة", foodContractReference: "عقد مخالف"), to: "food_company")
        let unifiedWord = customization.effective(for: "food_company")
        try check(unifiedWord.fixedNumber == "رقم وهمي" && unifiedWord.foodContractReference == "عقد وهمي", "Word fixed references stay unified")
        let updatedCustomization = try JSONEncoder().encode(customization)
        try check(try JSONDecoder().decode(TransferLetterCustomizationStore.self, from: updatedCustomization) == customization, "Word references backup encoding")
        let wordValues = try TransferWordValues.make(month: "تشرين الاول 2026", amount: 123_456,
            custom: .init(header: "ترويسة وهمية"), requested: ["MONTH_NUMBER", "YEAR", "SIGNATURE_DATE", "AMOUNT", "AMOUNT_WORDS", "HEADER"])
        try check(wordValues["MONTH_NUMBER"] == "10", "Word month number")
        try check(wordValues["YEAR"] == "2026", "Word year")
        try check(wordValues["AMOUNT"] == "123,456", "Word numeric amount grouping")
        try check(TransferWordGroupDraft.bodyNumber(wordValues["AMOUNT"] ?? "", adaptivePDF: true) == "١٢٣,٤٥٦", "PDF amount uses eastern digits")
        try check(TransferWordGroupDraft.bodyNumber(wordValues["YEAR"] ?? "", adaptivePDF: true) == "٢٠٢٦", "PDF body year uses eastern digits")
        try check(TransferWordGroupDraft.bodyNumber("123,456", adaptivePDF: false) == "123,456", "Word values remain unchanged")
        try check(wordValues["SIGNATURE_DATE"] == " / 10 / 2026" && wordValues["HEADER"] == "ترويسة وهمية", "Word signature date and customization")
        try check(wordValues["AMOUNT_WORDS"] == ArabicAmountWords.dinars(123_456), "Word amount in words")
        let generatedWord = FileManager.default.temporaryDirectory.appendingPathComponent("generated-word-\(UUID().uuidString).docx")
        defer { try? FileManager.default.removeItem(at: generatedWord) }
        try TransferWordDocument.write(blocks: [
            .paragraph(.init(text: "كتاب وهمي\nسطر آخر", halfPoints: 28, bold: true)),
            .table(.init(headers: ["الجهة", "المبلغ"], rows: [["جهة وهمية", "123,456"]], columnWeights: [3, 1])),
            .table(.init(headers: [], rows: [["عضو أول", "عضو ثان", "عضو ثالث"]], showBorders: false))
        ], destination: generatedWord)
        let generatedArchive = try Archive(url: generatedWord, accessMode: .read)
        guard let generatedBody = generatedArchive["word/document.xml"], generatedArchive["[Content_Types].xml"] != nil,
              generatedArchive["_rels/.rels"] != nil else { throw Failure(errorDescription: "generated Word package incomplete") }
        var generatedXML = Data()
        _ = try generatedArchive.extract(generatedBody) { generatedXML.append($0) }
        let generatedText = String(decoding: generatedXML, as: UTF8.self)
        try check(generatedText.contains("جهة وهمية") && generatedText.contains("123,456") &&
                  generatedText.contains("<w:br/>") && generatedText.contains("<w:tblBorders>") &&
                  generatedText.contains("<w:gridCol w:w=\"7654\"/>") && generatedText.contains("w:val=\"nil\"") &&
                  generatedText.contains("<w:cantSplit/>"), "generated Word contents and table")
        let wordFigures = TransferLetterFigures(month: "تشرين الاول 2026", foodFund: 3, foodTax: 5,
            foodCompany: 92, healthcare: 20, policeFundDonations: 30, sports: 40,
            incomeTax: 11, socialProtection: 13, contractNominalShare: 17,
            contractRetirement: 19, payrollCash: 23)
        try check(try TransferWordValues.payrollAmount(bookID: "food_company", figures: wordFigures) == 92, "Word company source")
        try check(try TransferWordValues.payrollAmount(bookID: "food_tax", figures: wordFigures) == 5, "Word food tax source")
        try check(try TransferWordValues.payrollAmount(bookID: "tax_social", figures: wordFigures) == 24, "Word treasury source")
        try check(try TransferWordValues.payrollAmount(bookID: "contracts", figures: wordFigures) == 36, "Word contract source")
        try check(try TransferWordValues.payrollAmount(bookID: "cash_salary", figures: wordFigures) == 23, "Word cash source")
        let treasuryRows = try TransferWordTables.treasury(wordFigures).rows
        try check(treasuryRows.count == 3 && treasuryRows[0][2] == "13" && treasuryRows[1][2] == "11" && treasuryRows[2][2] == "24", "Word tax and social protection table")
        let contractRows = try TransferWordTables.contracts(wordFigures).rows
        try check(contractRows.count == 1 && contractRows[0] == ["19", "17", "36"], "Word contract amounts")
        let largeFigures = TransferLetterFigures(month: "تشرين الاول 2026", foodFund: 3, foodTax: 5,
            foodCompany: 92, healthcare: 20, policeFundDonations: 30, sports: 40,
            incomeTax: 56_204_581, socialProtection: 21_201_486, contractNominalShare: 1_234_567,
            contractRetirement: 2_000_000, payrollCash: 23)
        let easternTreasury = try TransferWordTables.treasury(largeFigures, eastern: true).rows
        try check(easternTreasury.map { $0[2] } == ["٢١,٢٠١,٤٨٦", "٥٦,٢٠٤,٥٨١", "٧٧,٤٠٦,٠٦٧"], "PDF treasury table formats amounts")
        let easternContracts = try TransferWordTables.contracts(largeFigures, eastern: true).rows
        try check(easternContracts == [["٢,٠٠٠,٠٠٠", "١,٢٣٤,٥٦٧", "٣,٢٣٤,٥٦٧"]], "PDF contract table formats amounts")
        let wordCashList = TransferCashList(month: wordFigures.month, employees: [
            .init(id: 1, name: "موظف وهمي", rank: "رتبة وهمية", workplace: "قسم وهمي", amount: 23)
        ])
        let attachmentTable = TransferWordDocument.Table(headers: ["الاسم"], rows: [["أول"], ["ثان"], ["ثالث"], ["المجموع"]], boldLastRow: true)
        let attachment = try TransferWordTables.attachment(for: attachmentTable)
        try check(attachment.text == "المرفقات:\nقائمة أسماء عدد (٣)", "attachment count excludes total row")
        do {
            _ = try TransferWordTables.attachment(for: nil)
            throw Failure(errorDescription: "missing attachment list accepted")
        } catch is Failure { throw Failure(errorDescription: "missing attachment list accepted") }
        catch { }
        let cashRows = try TransferWordTables.cash(wordCashList, figures: wordFigures).rows
        try check(cashRows.count == 2 && cashRows[0][0] == "1" && cashRows[0][4] == "23" && cashRows[1][4] == "23", "Word cash list and total")
        do {
            let wrongCash = TransferCashList(month: wordFigures.month, employees: [
                .init(id: 1, name: "موظف وهمي", rank: "رتبة وهمية", workplace: "قسم وهمي", amount: 22)
            ])
            _ = try TransferWordTables.cash(wrongCash, figures: wordFigures)
            throw Failure(errorDescription: "inconsistent Word cash list accepted")
        } catch is Failure { throw Failure(errorDescription: "inconsistent Word cash list accepted") }
        catch { }
        var incompleteContracts = wordFigures
        incompleteContracts.missingContractNominal = 1
        do {
            _ = try TransferWordValues.payrollAmount(bookID: "contracts", figures: incompleteContracts)
            throw Failure(errorDescription: "incomplete contract amount accepted")
        } catch is Failure { throw Failure(errorDescription: "incomplete contract amount accepted") }
        catch { }
        do {
            _ = try TransferWordValues.payrollAmount(bookID: "water", figures: wordFigures)
            throw Failure(errorDescription: "entity amount guessed from payroll")
        } catch is Failure { throw Failure(errorDescription: "entity amount guessed from payroll") }
        catch { }
        do {
            _ = try TransferWordValues.make(month: "تشرين الاول 2026", amount: -1, custom: .init(), requested: ["AMOUNT"])
            throw Failure(errorDescription: "invalid Word amount accepted")
        } catch is Failure { throw Failure(errorDescription: "invalid Word amount accepted") }
        catch { }
        do {
            _ = try TransferWordValues.make(month: "تشرين الاول 2026", amount: 100, custom: .init(), requested: ["HEADER"])
            throw Failure(errorDescription: "missing Word customization accepted")
        } catch is Failure { throw Failure(errorDescription: "missing Word customization accepted") }
        catch { }
        let iban = "IQ06TEST123000000000001"
        let fakeBeneficiary = "IQ76TEST123000000000002"
        try check(TransferRules.validIBAN(fakeBeneficiary), "synthetic beneficiary IBAN")
        let fakeReference = "حساب الدافع \(iban) حساب المستفيد \(fakeBeneficiary)"
        try check(try TransferWordReferenceAccounts.beneficiary(in: fakeReference, payerIBAN: iban) == fakeBeneficiary, "Word beneficiary reference account")
        let decoratedReference = "حساب الدافع IQ06-TEST123000000000001 حساب المستفيد IQ76\u{200f}TEST123000000000002"
        try check(try TransferWordReferenceAccounts.beneficiary(in: decoratedReference, payerIBAN: iban) == fakeBeneficiary, "Word reference formatting marks")
        do {
            _ = try TransferWordReferenceAccounts.beneficiary(in: "\(iban) \(fakeBeneficiary) \(fakeBeneficiary)", payerIBAN: iban)
            throw Failure(errorDescription: "ambiguous reference beneficiary accepted")
        } catch is Failure { throw Failure(errorDescription: "ambiguous reference beneficiary accepted") }
        catch { }
        let account = SavedExecutionAccount(entity: "جهة وهمية", iban: iban, branch: "مصرف الرافدين فرع تجريبي", swift: "TESTIQBAAAA")
        let anbar = SavedExecutionAccount(entity: "جهة ثانية", iban: iban, branch: "مصرف الرافدين فرع الانبار", swift: "TESTIQBAAAA")
        let other = SavedExecutionAccount(entity: "جهة ثالثة", iban: iban, branch: "مصرف الرشيد فرع تجريبي", swift: "TESTIQBAAAA")
        try check(TransferRules.classify(account) == .rafidain && TransferRules.classify(anbar) == .anbar && TransferRules.classify(other) == .otherBanks, "classification")
        let ambiguous = SavedExecutionAccount(entity: "جهة وهمية", iban: iban, branch: "مصرف الرافدين محافظة الانبار فرع آخر", swift: "TESTIQBAAAA")
        try check(TransferRules.classify(ambiguous) == .unresolved, "ambiguous Anbar branch")
        let newBank = SavedExecutionAccount(entity: "جهة وهمية", iban: iban, branch: "مصرف تجريبي فرع تجريبي", swift: "TESTIQBAAAA")
        let incompleteBank = SavedExecutionAccount(entity: "جهة وهمية", iban: iban, branch: "فرع تجريبي", swift: "TESTIQBAAAA")
        try check(TransferRules.classify(newBank) == .otherBanks && TransferRules.classify(incompleteBank) == .unresolved, "other explicit banks and unclear branches")
        let sampleRows = (0..<44).map { i in ["\(i + 1)", "جهة وهمية", "IQ00TEST000000000000000", "فرع تجريبي", "100000"] }
        let widths: [CGFloat] = [30, 145, 150, 105, 90]
        let singlePage = try TransferSinglePageFit.fit(rows: sampleRows, widths: widths, availableHeight: 700, fontName: ReportFont.regular(10).fontName)
        try check(singlePage.rowHeights.count == 44 && singlePage.rowHeights.reduce(0, +) <= 700, "single-page group layout")
        let compactPage = try TransferSinglePageFit.fit(rows: sampleRows, widths: widths, availableHeight: 680,
                                                       fontName: ReportFont.bold(10).fontName, maximumSize: 10.8, minimumSize: 7, verticalPadding: 2)
        try check(compactPage.rowHeights.count == 44 && compactPage.rowHeights.reduce(0, +) <= 680, "reference-style group layout")
        do {
            _ = try TransferSinglePageFit.fit(rows: Array(repeating: sampleRows[0], count: 500), widths: widths, availableHeight: 700, fontName: ReportFont.regular(10).fontName)
            throw Failure(errorDescription: "overflowing single-page table accepted")
        } catch is Failure { throw Failure(errorDescription: "overflowing single-page table accepted") }
        catch { }
        try check(TransferRules.classify(nil) == .unresolved && TransferRules.validIBAN(iban) && !TransferRules.validIBAN("IQ00"), "invalid accounts")
        try check(TransferRules.localAccountDigits(iban) == String(iban.suffix(15)) && TransferRules.localAccountDigits("IQ00") == nil, "local account from Iraqi IBAN")
        let localOnly = SavedExecutionAccount(entity: "صندوق الاسكان وهمي", iban: "", branch: "الرافدين / فرع الانبار", swift: "", localAccount: "123456789012345")
        let conflict = SavedExecutionAccount(entity: "صندوق الاسكان وهمي", iban: iban, branch: "الرافدين / فرع الانبار", swift: "", localAccount: "123456789012345")
        try check(TransferRules.individualLocalAccount(localOnly) == "123456789012345" && TransferRules.individualLocalAccount(conflict) == nil, "local account and conflicting IBAN")
        let accountRoundtrip = try ExecutionAccountStore.decode(ExecutionAccountStore.encode([localOnly]))
        try check(accountRoundtrip.first?.localAccount == localOnly.localAccount && accountRoundtrip.first?.iban == "", "local account storage roundtrip")
        let oldAccount = Data("[{\"entity\":\"جهة وهمية\",\"iban\":\"\",\"branch\":\"\",\"swift\":\"\"}]".utf8)
        try check(try ExecutionAccountStore.decode(oldAccount).first?.localAccount == nil, "older account without local field")
        let backupAccount = BackupFormat.AccountRecord(entity: localOnly.entity, iban: localOnly.iban, branch: localOnly.branch, swift: localOnly.swift, localAccount: localOnly.localAccount)
        try check(try JSONDecoder().decode(BackupFormat.AccountRecord.self, from: JSONEncoder().encode(backupAccount)).localAccount == localOnly.localAccount, "local account backup roundtrip")
        let group = ReportGroup(kind: .deductions, month: "تشرين الاول 2026", title: "جهة وهمية", count: 1, total: 1200, byEntity: false)
        let entityRows = (0..<60).map { index in
            ReportRow(id: index, name: "اسم وهمي طويل جداً لغرض اختبار وضوح الاسم الكامل رقم \(index)", rank: "موظف", workplace: "", amount: 20, note: "رقم وتاريخ إضبارة وهمية طويلة لغرض اختبار التفاف النص", entity: "جهة وهمية")
        }
        let entitySheet = ReportSheet.make(group: group, rows: entityRows)
        try check(entitySheet.entityDeduction && entitySheet.deductionList && !entitySheet.landscape && entitySheet.columns.map(\.title) == ["ت", "الرتبة", "الاسم الكامل", "المبلغ"], "single-entity report portrait and columns")
        let entityXML = XLSXWriter.worksheet(entitySheet)
        try check(entityXML.contains("orientation=\"portrait\"") && entityXML.contains("اسم وهمي طويل") && !entityXML.contains("جهة التنفيذ"), "entity Excel retains names and portrait setup")
        try check(!entityXML.contains("SUM(C4:") && entityXML.contains("SUM(D4:D63)") && !entityXML.contains("إضبارة وهمية"), "agency names are not summary counts")
        try agencyLayoutChecks()
        let combinedGroup = ReportGroup(kind: .deductions, month: group.month, title: group.title, count: 1, total: 1200, byEntity: true)
        let combinedSheet = ReportSheet.make(group: combinedGroup, rows: entityRows)
        try check(combinedSheet.columns.contains { $0.title == "جهة التنفيذ" } && combinedSheet.rows[0].contains("جهة وهمية"), "combined entities retain branch identity")
        let mixedRow = ReportRow(id: 100, name: "منتسب وهمي", rank: "موظف", workplace: "", amount: 20, note: "", entity: "جهة أخرى")
        let mixedSheet = ReportSheet.make(group: group, rows: entityRows + [mixedRow])
        try check(mixedSheet.columns.contains { $0.title == "جهة التنفيذ" } && mixedSheet.rows.last?.contains("جهة أخرى") == true, "unexpected mixed entity preserves source")
        let entityPDFURL = FileManager.default.temporaryDirectory.appendingPathComponent("entity-test-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: entityPDFURL) }
        try PDFReportWriter.write(entitySheet, to: entityPDFURL)
        guard let entityPDF = PDFDocument(url: entityPDFURL) else { throw Failure(errorDescription: "entity PDF could not be opened") }
        try check(entityPDF.pageCount > 1 && (0..<entityPDF.pageCount).allSatisfy { index in
            guard let bounds = entityPDF.page(at: index)?.bounds(for: .mediaBox) else { return false }
            return bounds.width < bounds.height
        }, "long entity PDF wraps across portrait pages")
        let resolvedEntities = TransferEntityResolution.make(groups: [group], missing: [:], figures: nil, accounts: [account], categories: [:], payrollLinks: [:], linksValid: true)
        try check(resolvedEntities.count == 1 && resolvedEntities.first?.category == .rafidain && resolvedEntities.first?.account?.key == account.key, "shared transfer entity classification")
        let item = TransferEntity(group: group, account: account, category: .rafidain, missingAmounts: 0)
        let letterLink = TransferLetterEntityLinks.Link(item)
        let nextMonth = ReportGroup(kind: .deductions, month: "كانون الأول 2026", title: group.title, count: 1, total: 1500, byEntity: false)
        let nextEntity = TransferEntity(group: nextMonth, account: account, category: .rafidain, missingAmounts: 0)
        let encodedLetterLinks = try JSONEncoder().encode(["ramadi": letterLink])
        let decodedLetterLinks = try TransferLetterEntityLinks.decode(encodedLetterLinks)
        try check(BackupFormat.settingsKeys.contains(TransferLetterEntityLinks.settingsKey) && decodedLetterLinks["ramadi"] == letterLink, "letter entity link backup")
        try check(TransferLetterEntityLinks.resolve(letterLink, candidates: [nextEntity], accountLinks: Data())?.id == nextEntity.id, "letter entity link survives month change")
        try check(TransferLetterEntityLinks.resolve(letterLink, candidates: [nextEntity, nextEntity], accountLinks: Data()) == nil, "ambiguous linked entity rejected")
        let changedAccount = SavedExecutionAccount(entity: account.entity, iban: "IQ00", branch: account.branch, swift: account.swift)
        let changedEntity = TransferEntity(group: nextMonth, account: changedAccount, category: .rafidain, missingAmounts: 0)
        try check(TransferLetterEntityLinks.resolve(letterLink, candidates: [changedEntity], accountLinks: Data()) == nil, "changed beneficiary account rejected")
        let misplacedAnbar = TransferEntity(group: group, account: anbar, category: .rafidain, missingAmounts: 0)
        let misplacedRasheed = TransferEntity(group: group, account: other, category: .rafidain, missingAmounts: 0)
        try check(!TransferRules.issues(misplacedAnbar).isEmpty && !TransferRules.issues(misplacedRasheed).isEmpty,
                  "account bank must match transfer group")
        do {
            _ = try TransferRules.csv([misplacedAnbar], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
            throw Failure(errorDescription: "Anbar branch accepted in grouped CSV")
        } catch is Failure { throw Failure(errorDescription: "Anbar branch accepted in grouped CSV") }
        catch { }
        let bankTitle = "مصرف الرافدين/فرع الانبار"
        let bankGroup = ReportGroup(kind: .deductions, month: group.month, title: bankTitle, count: 1, total: 1200, byEntity: false)
        let directBank = TransferEntity(group: bankGroup, account: nil, category: .anbar, missingAmounts: 0)
        try check(directBank.isDirectAnbarBank && TransferRules.issues(directBank).isEmpty, "Anbar bank source uses individual letter without beneficiary account")
        try check(TransferAccountLinks.allowsDirectAnbar(title: bankTitle, data: Data()), "direct Anbar source is permitted")
        try check(!TransferAccountLinks.allowsDirectAnbar(title: "مصرف الرافدين فرع آخر", data: Data()), "other branches are not direct Anbar")
        try check(!TransferAccountLinks.allowsDirectAnbar(title: bankTitle, data: Data("invalid".utf8)), "corrupt links do not bypass beneficiary selection")
        let explicitMissing = try JSONEncoder().encode([TransferAccountLinks.sourceKey(bankTitle): "حساب غير موجود"])
        try check(!TransferAccountLinks.allowsDirectAnbar(title: bankTitle, data: explicitMissing), "explicit missing link is not bypassed")
        do {
            _ = try TransferRules.csv([directBank], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
            throw Failure(errorDescription: "direct Anbar source accepted in grouped CSV")
        } catch is Failure { throw Failure(errorDescription: "direct Anbar source accepted in grouped CSV") }
        catch { }
        let aliasAccount = SavedExecutionAccount(entity: "صندوق وهمي تسليف", iban: iban, branch: "مصرف الرشيد فرع تجريبي", swift: "TESTIQBAAAA")
        let linkedGroup = ReportGroup(kind: .deductions, month: group.month, title: "وزارة وهمية / صندوق وهمي", count: 1, total: 1200, byEntity: false)
        let mapKey = TransferAccountLinks.sourceKey(linkedGroup.title)
        let mapping = [mapKey: aliasAccount.key, "health": "حساب قديم"]
        let linkBytes = try JSONEncoder().encode(mapping)
        let restoredLinks = try TransferAccountLinks.decode(linkBytes)
        try check(BackupFormat.settingsKeys.contains("transferPayrollAccountLinks") && restoredLinks["health"] == "حساب قديم", "account links remain in backup settings")
        let lookup = [aliasAccount.key: aliasAccount, account.key: account]
        let resolved = TransferAccountLinks.resolve(title: linkedGroup.title, accounts: lookup, links: try TransferAccountLinks.decode(linkBytes))
        try check(resolved?.key == aliasAccount.key && TransferAccountLinks.authorizes(title: linkedGroup.title, account: aliasAccount, data: linkBytes), "explicit account link")
        try check(!TransferAccountLinks.authorizes(title: linkedGroup.title, account: account, data: linkBytes), "wrong linked account rejected")
        try check(!TransferAccountLinks.authorizes(title: linkedGroup.title, account: aliasAccount, data: Data("invalid".utf8)), "corrupt links rejected")
        let directOverride = try JSONEncoder().encode([TransferAccountLinks.sourceKey(group.title): aliasAccount.key])
        try check(!TransferAccountLinks.authorizes(title: group.title, account: account, data: directOverride), "explicit link overrides same-name automatic account")
        try check(TransferAccountLinks.resolve(title: linkedGroup.title, accounts: [:], links: mapping) == nil, "missing linked account does not silently match")
        let linkedItem = TransferEntity(group: linkedGroup, account: aliasAccount, category: .otherBanks, missingAmounts: 0, beneficiaryName: aliasAccount.entity)
        let linkedCSV = try TransferRules.csv([linkedItem], category: .otherBanks, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
        let linkedFields = String(decoding: linkedCSV, as: UTF8.self).components(separatedBy: "\r\n")[1].components(separatedBy: "|")
        try check(linkedFields[7] == aliasAccount.entity && linkedFields[8] == iban, "linked beneficiary name and account in CSV")
        try TransferGroupCSVCheck.validate(linkedCSV, entities: [linkedItem], category: .otherBanks, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
        let localGrouped = TransferEntity(group: group, account: localOnly, category: .rafidain, missingAmounts: 0)
        do {
            _ = try TransferRules.csv([localGrouped], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
            throw Failure(errorDescription: "local account accepted for grouped CSV")
        } catch is Failure { throw Failure(errorDescription: "local account accepted for grouped CSV") }
        catch { }
        let issuedLine = TransferIssuedLine(item)
        let namesA = [["موظف وهمي أ", "رتبة", "قسم", "600"], ["موظف وهمي ب", "رتبة", "قسم", "600"]]
        let namesB = [["موظف وهمي أ", "رتبة", "قسم", "600"], ["موظف وهمي ج", "رتبة", "قسم", "600"]]
        let hashA = try TransferIssuedDetails.fingerprint(namesA)
        try check(hashA == TransferIssuedDetails.fingerprint(namesA.reversed().map { $0 }), "name fingerprint must ignore order")
        try check(hashA != TransferIssuedDetails.fingerprint(namesB), "name substitution must change fingerprint")
        var namedLine = issuedLine; namedLine.detailHash = hashA
        var changedNames = issuedLine; changedNames.detailHash = try TransferIssuedDetails.fingerprint(namesB)
        let namedRecord = TransferIssuedRecord(id: UUID(), month: group.month, book: "كتاب وهمي", confirmedAt: .now, lines: [namedLine])
        try check(TransferIssuance.audit(current: [changedNames], records: [namedRecord], month: group.month).changed.count == 1, "changed names after confirmation")
        try check(TransferIssuance.audit(current: [issuedLine], records: [namedRecord], month: group.month).changed.isEmpty, "unread name list must not be a false mismatch")
        let issuedRecord = TransferIssuedRecord(id: UUID(), month: group.month, book: "كتاب وهمي", confirmedAt: .now, lines: [issuedLine])
        let ledgerBytes = try JSONEncoder().encode(TransferIssuance.Ledger(records: [issuedRecord]))
        let restoredLedger = try TransferIssuance.decode(ledgerBytes)
        let confirmedAudit = TransferIssuance.audit(current: [issuedLine], records: restoredLedger.records, month: group.month)
        try check(confirmedAudit.missing.isEmpty && confirmedAudit.changed.isEmpty, "manual issuance survives backup encoding")
        let noConfirmation = TransferIssuance.audit(current: [issuedLine], records: [], month: group.month)
        try check(noConfirmation.missing.count == 1, "preview does not confirm issuance")
        let changedGroup = ReportGroup(kind: .deductions, month: group.month, title: group.title, count: 1, total: 1201, byEntity: false)
        let changedLine = TransferIssuedLine(TransferEntity(group: changedGroup, account: account, category: .rafidain, missingAmounts: 0))
        let changedAudit = TransferIssuance.audit(current: [changedLine], records: [issuedRecord, issuedRecord], month: group.month)
        try check(changedAudit.changed.count == 1 && changedAudit.repeated.count == 1, "changed and duplicate confirmations")
        try check(TransferIssuance.audit(current: [], records: [issuedRecord], month: group.month).absent.count == 1, "removed confirmed entity")
        try check(TransferIssuance.audit(current: [issuedLine], records: [issuedRecord], month: "شهر آخر").missing.count == 1, "confirmation month isolation")
        var legacyLine = issuedLine; legacyLine.sourceIdentity = nil
        let legacyRecord = TransferIssuedRecord(id: UUID(), month: group.month, book: "قديم وهمي", confirmedAt: .now, lines: [legacyLine])
        try check(TransferIssuance.audit(current: [issuedLine], records: [legacyRecord], month: group.month).changed.isEmpty, "legacy records do not report identity metadata as a change")
        let extraGroup = ReportGroup(kind: .deductions, month: group.month, title: "جهة جديدة وهمية", count: 1, total: 700, byEntity: false)
        let extraLine = TransferIssuedLine(TransferEntity(group: extraGroup, account: account, category: .rafidain, missingAmounts: 0))
        var changedWithNames = changedLine; changedWithNames.detailHash = try TransferIssuedDetails.fingerprint(namesB)
        let groupChanges = try TransferGroupIssuance.differences(old: [namedLine], current: [changedWithNames, extraLine])
        try check(groupChanges.count == 2 && groupChanges.contains { $0.id.hasPrefix("new|") } && groupChanges.contains { $0.details.count >= 2 }, "group additions, amounts, and name changes")
        let followingGroup = ReportGroup(kind: .deductions, month: "تشرين الثاني 2026", title: group.title, count: 1, total: group.total, byEntity: false)
        var followingLine = TransferIssuedLine(TransferEntity(group: followingGroup, account: account, category: .rafidain, missingAmounts: 0))
        followingLine.detailHash = hashA
        try check(try TransferGroupIssuance.differences(old: [namedLine], current: [followingLine]).isEmpty, "cross-month identity remains stable")
        let removedChanges = try TransferGroupIssuance.differences(old: [namedLine, extraLine], current: [namedLine])
        try check(removedChanges.count == 1 && removedChanges[0].id.hasPrefix("missing|"), "removed group entity")
        do {
            _ = try TransferGroupIssuance.differences(old: [namedLine, namedLine], current: [namedLine])
            throw Failure(errorDescription: "ambiguous group identity accepted")
        } catch is Failure { throw Failure(errorDescription: "ambiguous group identity accepted") }
        catch { }
        let groupOld = TransferIssuedRecord(id: UUID(), month: group.month, book: "مجموعة وهمية", confirmedAt: Date(timeIntervalSince1970: 10), lines: [namedLine], groupCategory: TransferCategory.rafidain.rawValue)
        let groupNew = TransferIssuedRecord(id: UUID(), month: group.month, book: "مجموعة وهمية", confirmedAt: Date(timeIntervalSince1970: 20), lines: [changedWithNames, extraLine], groupCategory: TransferCategory.rafidain.rawValue, note: "مراجعة وهمية", groupChanges: ["تغير وهمي"])
        let activeGroups = TransferIssuance.activeRecords([groupOld, groupNew], month: group.month)
        try check(activeGroups.count == 1 && activeGroups[0].id == groupNew.id, "latest group confirmation supersedes earlier snapshot")
        let bankGroupSuggestions = try BankReconciliation.groupSuggestions(records: [groupOld, groupNew], month: group.month)
        try check(bankGroupSuggestions.count == 1 && bankGroupSuggestions[0].confirmationID == groupNew.id &&
                  bankGroupSuggestions[0].amount == Int64(changedWithNames.amount + extraLine.amount), "bank reconciliation uses one latest grouped transfer")
        try check(try BankReconciliation.groupSuggestions(records: [groupOld, groupNew], month: "تشرين الثاني 2026").isEmpty, "bank group suggestion month isolation")
        let activeAudit = TransferIssuance.audit(current: [changedWithNames, extraLine], records: [groupOld, groupNew], month: group.month)
        try check(activeAudit.changed.isEmpty && activeAudit.missing.isEmpty && activeAudit.repeated.isEmpty, "group reconfirmation does not create duplicates")
        let groupLedger = try TransferIssuance.decode(JSONEncoder().encode(TransferIssuance.Ledger(records: [groupOld, groupNew])))
        try check(groupLedger.records.last?.note == "مراجعة وهمية" && groupLedger.records.last?.groupChanges == ["تغير وهمي"], "group notes and changes survive backup encoding")
        try check(TransferGroupIssuance.latest(records: groupLedger.records, category: .rafidain, month: group.month)?.id == groupNew.id, "latest same-month group record")
        let nextGroupMonth = "تشرين الثاني 2026"
        try check(TransferGroupIssuance.previous(records: groupLedger.records, category: .rafidain, month: nextGroupMonth)?.id == groupNew.id, "previous month comparison")
        do { _ = try TransferIssuance.decode(Data("invalid".utf8)); throw Failure(errorDescription: "invalid issuance ledger accepted") }
        catch is Failure { throw Failure(errorDescription: "invalid issuance ledger accepted") }
        catch { }
        let coverage = TransferDraftCoverage()
        let revision = TransferDraftRevision(sourceKey: "revision-1", accounts: Data(), categories: Data(), payrollLinks: Data(), customization: Data(), references: Data(), payerName: "دافع وهمي", payerIBAN: iban)
        let otherRevision = TransferDraftRevision(sourceKey: "revision-2", accounts: Data(), categories: Data(), payrollLinks: Data(), customization: Data(), references: Data(), payerName: "دافع وهمي", payerIBAN: iban)
        coverage.record(revision: revision, entityIDs: [item.id], bookID: "group")
        coverage.record(revision: revision, entityIDs: [item.id], bookID: "group")
        try check(coverage.records(for: revision)[item.id]?.count == 1, "repeated preview is not duplicate")
        coverage.record(revision: revision, entityIDs: [item.id], bookID: "individual")
        try check(coverage.records(for: revision)[item.id]?.count == 2 && coverage.records(for: otherRevision).isEmpty, "coverage duplicate and revision isolation")
        coverage.discardIfDifferent(otherRevision)
        try check(coverage.records(for: revision).isEmpty, "coverage invalidated after source change")
        let individualEntity = TransferEntity(group: group, account: anbar, category: .anbar, missingAmounts: 0)
        try check(TransferArchiveCoverage.unlinked(entities: [item, individualEntity], linkedEntityKeys: []).count == 1, "unlinked individual entity")
        try check(TransferArchiveCoverage.unlinked(entities: [item, individualEntity], linkedEntityKeys: [ArabicText.normalize(group.title)]).isEmpty, "linked individual entity")
        let secondGroup = ReportGroup(kind: .deductions, month: group.month, title: "جهة وهمية ثانية", count: 1, total: 1800, byEntity: false)
        let secondItem = TransferEntity(group: secondGroup, account: account, category: .rafidain, missingAmounts: 0)
        let wordGroup = try TransferWordGroupPlan(allEntities: [item, secondItem], category: .rafidain,
            month: group.month, payer: "دافع وهمي", payerIBAN: iban)
        try check(wordGroup.total == 3000 && wordGroup.table.rows.count == 3 &&
                  wordGroup.table.rows[0][1] == group.title && wordGroup.table.rows[1][4] == "1,800" &&
                  wordGroup.table.rows[2][4] == "3,000", "Word group rows and total")
        _ = try TransferGroupCSVCheck.validate(wordGroup.csv, entities: [item, secondItem], category: .rafidain,
            month: group.month, payer: "دافع وهمي", payerIBAN: iban)
        let groupText = TransferWordGroupDraft.LetterText(header: "ترويسة وهمية", fixedNumber: "رقم وهمي",
            committee: ["عضو أول", "عضو ثان", "عضو ثالث"], footer: "هامش وهمي")
        let emptyFooter = "نسخة منه الى:\n. (" + String(repeating: " ", count: 106) + ") للتفضل بالاطلاع وإعلامنا الاستلام.\n. مستلم (مذكور)"
        let expandedFooter = TransferWordGroupDraft.footerWritingSpace(emptyFooter)
        try check(expandedFooter.contains("(" + String(repeating: "\u{00A0}", count: 50) + ")") && expandedFooter.contains("(مذكور)") && TransferWordGroupDraft.footerWritingSpace(expandedFooter) == expandedFooter, "group footer keeps a visible handwriting gap without changing filled parentheses")
        let wideFooter = "نسخة منه الى:\n. () للتفضل بالاطلاع وإعلامنا الاستلام... مع التقدير.\n. جهة (مذكورة)"
        let measuredFooter = TransferWordGroupDraft.fittedFooter(wideFooter, width: 160) { Double($0.count) }
        let fittedLine = measuredFooter.components(separatedBy: "\n")[1]
        try check(fittedLine.count <= 152 && fittedLine.count > 150 && fittedLine.contains("مع التقدير") && measuredFooter.contains("(مذكورة)") && TransferWordGroupDraft.fittedFooter(measuredFooter, width: 160, measure: { Double($0.count) }) == measuredFooter, "group footer fills available width without moving the ending or changing filled parentheses")
        for (pdf, fontName, width) in [(false, "TimesNewRomanPSMT", 510.3), (true, "TimesNewRomanPS-BoldMT", 519.3)] {
            guard let font = UIFont(name: fontName, size: 12) else { throw Failure(errorDescription: "group footer font unavailable") }
            let result = TransferWordGroupDraft.footerWritingSpace(wideFooter, adaptivePDF: pdf)
            let line = result.components(separatedBy: "\n")[1]
            let face = CTFontCreateWithName(font.fontName as CFString, 12, nil)
            func measured(_ text: String) -> Double {
                let value = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): face])
                return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(value), nil, nil, nil)
            }
            try check(measured(line) <= width - 8 + 0.5 && measured(line) >= width - 16, "group footer visually approaches the printable edge without overflow")
        }
        let spacedText = TransferWordGroupDraft.LetterText(header: groupText.header, fixedNumber: groupText.fixedNumber, committee: groupText.committee, footer: emptyFooter)
        let spacedDraft = FileManager.default.temporaryDirectory.appendingPathComponent("group-footer-\(UUID().uuidString).docx")
        defer { try? FileManager.default.removeItem(at: spacedDraft) }
        try TransferWordGroupDraft.write(plan: wordGroup, month: group.month, payerIBAN: iban, text: spacedText, destination: spacedDraft)
        try TransferWordVerification.verify(url: spacedDraft, month: group.month, amount: wordGroup.total, payerIBAN: iban, text: spacedText, table: wordGroup.table, footerOverride: expandedFooter)
        let groupDraft = FileManager.default.temporaryDirectory.appendingPathComponent("group-word-\(UUID().uuidString).docx")
        defer { try? FileManager.default.removeItem(at: groupDraft) }
        try TransferWordGroupDraft.write(plan: wordGroup, month: group.month, payerIBAN: iban, text: groupText, destination: groupDraft)
        let draftArchive = try Archive(url: groupDraft, accessMode: .read)
        guard let draftBody = draftArchive["word/document.xml"] else { throw Failure(errorDescription: "Word group draft missing") }
        var draftData = Data()
        _ = try draftArchive.extract(draftBody) { draftData.append($0) }
        let draftText = String(decoding: draftData, as: UTF8.self)
        try check(draftText.contains("جهة وهمية ثانية") && draftText.contains("المجموع") &&
                  draftText.contains("3000") && draftText.contains("عضو أول"), "Word group draft and source")
        do {
            try TransferWordGroupDraft.write(plan: wordGroup, month: "أيلول 2026", payerIBAN: iban, text: groupText,
                destination: FileManager.default.temporaryDirectory.appendingPathComponent("wrong-group-\(UUID().uuidString).docx"))
            throw Failure(errorDescription: "Word group wrong month accepted")
        } catch is Failure { throw Failure(errorDescription: "Word group wrong month accepted") }
        catch { }
        do {
            try TransferWordGroupDraft.write(plan: wordGroup, month: group.month, payerIBAN: fakeBeneficiary, text: groupText,
                destination: FileManager.default.temporaryDirectory.appendingPathComponent("wrong-payer-\(UUID().uuidString).docx"))
            throw Failure(errorDescription: "Word group wrong payer accepted")
        } catch is Failure { throw Failure(errorDescription: "Word group wrong payer accepted") }
        catch { }
        do {
            let unknown = TransferEntity(group: secondGroup, account: nil, category: .unresolved, missingAmounts: 0)
            _ = try TransferWordGroupPlan(allEntities: [item, unknown], category: .rafidain,
                month: group.month, payer: "دافع وهمي", payerIBAN: iban)
            throw Failure(errorDescription: "unresolved Word group accepted")
        } catch is Failure { throw Failure(errorDescription: "unresolved Word group accepted") }
        catch { }
        let individualRows = [ReportRow(id: 1, name: "موظف وهمي", rank: "موظف", workplace: "قسم وهمي", amount: 1200, note: "", entity: group.title)]
        try check(TransferAnbarTablePDF.matchesExtractedCell("موظف وھمي", expected: "موظف وهمي"), "PDF heh extraction")
        try check(TransferAnbarTablePDF.matchesExtractedCell("جھه وھمیه", expected: "جهه وهميه"), "PDF heh and yeh extraction")
        try check(!TransferAnbarTablePDF.matchesExtractedCell("موظف وحمي", expected: "موظف وهمي"), "different name must not match")
        try check(!TransferAnbarTablePDF.matchesExtractedCell("موظف وهمي", expected: "موظف وھمي"), "source doachashmee remains distinct")
        try check(!TransferAnbarTablePDF.matchesExtractedCell("موظف وهمي", expected: "موظف وهمی"), "source Persian yeh remains distinct")
        _ = try TransferIndividualPlan(kind: .water, group: group, rows: individualRows, missingAmounts: 0)
        let blankAnbarURL = FileManager.default.temporaryDirectory.appendingPathComponent("anbar-test-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: blankAnbarURL) }
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { $0.beginPage() }.write(to: blankAnbarURL)
        let inlinePlan = try TransferIndividualPlan(kind: .rafidainAnbar, group: group, rows: individualRows, missingAmounts: 0)
        let wordAnbarRows = try TransferWordTables.anbar(inlinePlan).rows
        try check(wordAnbarRows.count == 2 && wordAnbarRows[0][2] == "موظف وهمي" &&
                  wordAnbarRows[0][3] == "1200" && wordAnbarRows[1][3] == "1200", "Word Anbar employees and total")
        let inlinePDF = try await TransferAnbarTablePDF.make(blankLetter: blankAnbarURL, plan: inlinePlan)
        defer { try? FileManager.default.removeItem(at: inlinePDF.deletingLastPathComponent()) }
        try check(PDFDocument(url: inlinePDF)?.pageCount == 1, "inline Anbar table")
        let manyRows = (1...25).map { i in ReportRow(id: i, name: "موظف وهمي \(i)", rank: "موظف", workplace: "قسم وهمي", amount: 100, note: "", entity: group.title) }
        let manyGroup = ReportGroup(kind: .deductions, month: group.month, title: group.title, count: 25, total: 2500, byEntity: false)
        let manyPlan = try TransferIndividualPlan(kind: .rafidainAnbar, group: manyGroup, rows: manyRows, missingAmounts: 0)
        let separatePDF = try await TransferAnbarTablePDF.make(blankLetter: blankAnbarURL, plan: manyPlan)
        defer { try? FileManager.default.removeItem(at: separatePDF.deletingLastPathComponent()) }
        try check(PDFDocument(url: separatePDF)?.pageCount == 2, "separate Anbar table")
        let wrongRows = [ReportRow(id: 1, name: "موظف وهمي", rank: "موظف", workplace: "قسم وهمي", amount: 1199, note: "", entity: group.title)]
        do {
            _ = try TransferIndividualPlan(kind: .water, group: group, rows: wrongRows, missingAmounts: 0)
            throw Failure(errorDescription: "individual total mismatch accepted")
        } catch is Failure { throw Failure(errorDescription: "individual total mismatch accepted") }
        catch { }
        let twoPeople = [individualRows[0], ReportRow(id: 2, name: "موظف آخر وهمي", rank: "موظف", workplace: "قسم وهمي", amount: 100, note: "", entity: group.title)]
        let twoGroup = ReportGroup(kind: .deductions, month: group.month, title: group.title, count: 2, total: 1300, byEntity: false)
        do {
            _ = try TransferIndividualPlan(kind: .water, group: twoGroup, rows: twoPeople, missingAmounts: 0)
            throw Failure(errorDescription: "multiple water employees accepted")
        } catch is Failure { throw Failure(errorDescription: "multiple water employees accepted") }
        catch { }
        let exportMidnight = ISO8601DateFormatter().date(from: "2026-12-01T21:00:00Z")!
        do {
            let xlsx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
            defer { try? FileManager.default.removeItem(at: xlsx) }
            let titles = ["ت","اسم المستلم","المبلغ المدفوع","المصرف","سوفت كود","رقم الايبان"]
            let table = ReportSheet(header: "نموذج تجريبي", title: "حوالات تجريبية", columns: titles.enumerated().map {
                .init(title: $0.element, width: 24, kind: $0.offset == 2 ? .amount : .text)
            }, rows: [["1","مستفيد تجريبي","","مصرف تجريبي","TESTIQBA",iban],
                      ["2","مستفيد ثانٍ","","مصرف تجريبي / فرع آخر","TESTIQBA",fakeBeneficiary]],
               amounts: [100, 200])
            try XLSXWriter.write(table, to: xlsx)
            let payments = try BankCSVWorkbook.read(xlsx)
            let files = try BankCSVWorkbook.files(payments, payer: "جهة تجريبية", account: iban, information: "بيان تجريبي", date: exportMidnight)
            func mustReject(_ label: String, _ action: () throws -> Void) throws {
                do { try action() } catch { return }
                throw Failure(errorDescription: label)
            }
            for code in ["TESTIQBA", "TESTIQBA123"] {
                try check(TransferRules.swiftMatchesIBAN(code, fakeBeneficiary), "valid bank code")
                try check(!TransferRules.swiftMatchesIBAN(code, "IQ96RDBA123000000000001"), "different IBAN bank")
            }
            var conflict = payments
            conflict[1].bic = "RDBAIQBA123"
            try conflict[1].validate() // historical record remains readable
            try mustReject("edit accepted a different bank") { try conflict[1].validate(forTransfer: true) }
            try mustReject("partial batch issued") {
                _ = try BankCSVWorkbook.files(conflict, payer: "اختبار", account: iban, information: "اختبار")
            }
            let incorrect = SavedExecutionAccount(entity: "اختبار", iban: fakeBeneficiary, branch: "مصرف تجريبي", swift: "RDBAIQBA")
            try mustReject("directory allowed mismatch") { _ = try BeneficiaryDirectory.adding(incorrect, to: []) }
            let badSheet = ReportSheet(header: "اختبار", title: "تعارض", columns: table.columns,
                rows: [["1","مستفيد","","مصرف تجريبي","RDBAIQBA",fakeBeneficiary]], amounts: [100])
            try FileManager.default.removeItem(at: xlsx)
            try XLSXWriter.write(badSheet, to: xlsx)
            try mustReject("Excel allowed mismatch") { _ = try BankCSVWorkbook.read(xlsx) }
            let csv = String(decoding: files["مصرف تجريبي - TEST.csv"] ?? Data(), as: UTF8.self)
            try TransferRules.validateSavedCSV(Data(csv.utf8))
            try mustReject("saved CSV allowed mismatch") {
                try TransferRules.validateSavedCSV(Data(csv.replacingOccurrences(of: "TESTIQBA", with: "RDBAIQBA").utf8))
            }
            try check(payments.count == 2 && files.count == 1 && csv.components(separatedBy: "\r\n").count == 3 && csv.hasSuffix("|بيان تجريبي|SLEV"),
                      "import the beneficiary workbook and export CSV by bank")
        }
        for (instant, day) in [(exportMidnight.addingTimeInterval(-1), "20261201"), (exportMidnight, "20261202")] {
            let exported = try TransferRules.csv([item, secondItem], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban, date: instant)
            let rows = String(decoding: exported, as: UTF8.self).components(separatedBy: "\r\n").dropFirst()
            try check(rows.count == 2 && rows.allSatisfy { $0.hasPrefix(day) && $0.contains("|" + day + "|") }, "CSV reference and value date use the Baghdad export day")
        }
        let data = try TransferRules.csv([item, secondItem], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
        try TransferGroupCSVCheck.validate(data, entities: [item, secondItem], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.components(separatedBy: "\r\n")
        var alteredLines = lines
        var alteredFields = alteredLines[1].components(separatedBy: "|")
        alteredFields[4] = "1199"
        alteredLines[1] = alteredFields.joined(separator: "|")
        do {
            try TransferGroupCSVCheck.validate(Data(alteredLines.joined(separator: "\r\n").utf8), entities: [item, secondItem], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
            throw Failure(errorDescription: "altered group CSV amount accepted")
        } catch is Failure { throw Failure(errorDescription: "altered group CSV amount accepted") }
        catch { }
        try check(!data.starts(with: [0xef, 0xbb, 0xbf]) && lines.count == 3 && !text.hasSuffix("\n"), "encoding")
        let first = lines[1].components(separatedBy: "|")
        let secondCSV = lines[2].components(separatedBy: "|")
        try check(first.count == 11 && first[0] == first[1] + "300001" && secondCSV[0] == secondCSV[1] + "300002", "references")
        try check(first[4] == "1200" && first[5] == "IQD" && first[9] == "استقطاعات \(group.month)" && first[10] == "SLEV", "fields")
        do {
            _ = try TransferRules.csv([item, item], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
            throw Failure(errorDescription: "duplicate transfer accepted")
        } catch is Failure { throw Failure(errorDescription: "duplicate transfer accepted") }
        catch { }
        do {
            _ = try TransferRules.csv([item], category: .rafidain, month: "شهر آخر", payer: "دافع وهمي", payerIBAN: iban)
            throw Failure(errorDescription: "wrong transfer month accepted")
        } catch is Failure { throw Failure(errorDescription: "wrong transfer month accepted") }
        catch { }
        let otherItem = TransferEntity(group: group, account: other, category: .otherBanks, missingAmounts: 0)
        @MainActor func checkGroupTable() async throws {
            let tableProof = try await TransferGroupTablePDF.makeChecked(entities: [item, secondItem], category: .rafidain, month: group.month)
            let groupTable = tableProof.url
            defer { try? FileManager.default.removeItem(at: groupTable.deletingLastPathComponent()) }
            guard let groupTableDoc = PDFDocument(url: groupTable), let groupTableText = groupTableDoc.page(at: 0)?.string else { throw Failure(errorDescription: "group table PDF unreadable") }
            try check(groupTableDoc.pageCount == 1 && groupTableText.contains("1800") && groupTableText.contains("3000"), "group table rendered values")
            let fileProof = try TransferGroupCSVCheck.validate(data, entities: [item, secondItem], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
            let expectedProof = [TransferReconcileLine(sourceID: item.id, title: item.group.title, amount: 1200),
                                 TransferReconcileLine(sourceID: secondItem.id, title: secondItem.group.title, amount: 1800)]
            try check(TransferReconciliation.check(expected: expectedProof, book: tableProof.lines, file: fileProof, target: .grouped).isEmpty, "group PDF and CSV reconciliation")
            try check(!TransferReconciliation.check(expected: expectedProof, book: Array(tableProof.lines.dropLast()), file: fileProof, target: .grouped).isEmpty, "missing book row rejected")
            do {
                _ = try await TransferGroupTablePDF.make(entities: [item, item], category: .rafidain, month: group.month)
                throw Failure(errorDescription: "duplicate group table source accepted")
            } catch is Failure { throw Failure(errorDescription: "duplicate group table source accepted") }
            catch { }
        }
        try await checkGroupTable()
        let otherData = try TransferRules.csv([otherItem], category: .otherBanks, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
        let otherFields = String(decoding: otherData, as: UTF8.self).components(separatedBy: "\r\n")[1].components(separatedBy: "|")
        try check(otherFields[0] == otherFields[1] + "200001", "other bank reference")
        let invalid = TransferEntity(group: group, account: account, category: .rafidain, missingAmounts: 1)
        do {
            _ = try TransferRules.csv([invalid], category: .rafidain, month: group.month, payer: "دافع وهمي", payerIBAN: iban)
            throw Failure(errorDescription: "invalid amount accepted")
        } catch is Failure { throw Failure(errorDescription: "invalid amount accepted") }
        catch { }
        var summary = BankStatementSummary(month: group.month)
        summary.payrollCount = 1
        summary.contractCount = 1
        summary.contractNominal = 10001
        summary.contractRetirement = 200
        summary.cashNet = 700
        summary.breakdown = ["شركة عراق الجوال": 100000, "الرعاية الصحية": 100,
                             "صندوق شهداء الشرطة": 200, "النشاط الرياضي": 300,
                             "الضريبة": 400, "الحماية الاجتماعية": 500]
        let columns: Set<String> = ["الرعاية الصحية", "صندوق شهداء الشرطة", "النشاط الرياضي", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال", "الاسمي", "التوقيفات التقاعدية", "طريقة الدفع"]
        let figures = try TransferLetterFigureRules.make(summary: summary, available: columns)
        try check(figures.foodFund == 3000 && figures.foodTax == 1746 && figures.foodCompany == 95254, "food allocation")
        try check(figures.treasuryTotal == 900 && figures.contractNominalShare == 1201 && figures.contractTotal == 1401 && figures.payrollCash == 700, "letter totals")
        var expenseSummary = summary
        expenseSummary.bankDeductions = 50; expenseSummary.executionDeductions = 50; expenseSummary.executionCount = 2
        let expenseGroups = [ReportGroup(kind: .deductions, month: group.month, title: "جهة وهمية أ", count: 1, total: 20, byEntity: false),
                             ReportGroup(kind: .deductions, month: group.month, title: "جهة وهمية ب", count: 1, total: 30, byEntity: false)]
        let expenseManual = BankManualAmounts(accumulatedLeave: 10, employeeRewards: 5, singleList: 2)
        let expenseReport = try FundingExpenses.build(summary: expenseSummary, manual: expenseManual, groups: expenseGroups)
        try check(expenseReport.difference == 0 && expenseReport.total == expenseSummary.bankTotal + expenseManual.total, "expense rows match bank total without duplicate deductions")
        try check(expenseReport.rows.firstIndex(where: { $0.title == "مكافآت المنتسبين" }) == (expenseReport.rows.firstIndex(where: { $0.title == "الإجازات المتراكمة" }) ?? -2) + 1 && expenseReport.rows.filter { $0.title == "مكافآت المنتسبين" }.map(\.amount) == [5], "rewards follow accumulated leave and are counted once")
        try check(expenseReport.rows.first(where: { $0.title.contains("صافي الشركة") })?.amount == 95254 && expenseReport.rows.filter { $0.title.hasPrefix("جهة تنفيذ:") }.count == 2, "expense rows include company split and both entities")
        try check(expenseReport.rows.filter { $0.title.hasPrefix("جهة تنفيذ:") }.map(\.displayTitle) == ["جهة وهمية ب", "جهة وهمية أ"], "expense display uses original entity names without the added prefix")
        let originalPrefixedTitle = FundingExpenses.Row(id: 0, title: "جهة تنفيذ: جهة تنفيذ: اسم أصلي", amount: 1)
        try check(originalPrefixedTitle.displayTitle == "جهة تنفيذ: اسم أصلي" && originalPrefixedTitle.title == "جهة تنفيذ: جهة تنفيذ: اسم أصلي", "display removes only the prefix added by the app")
        let expenseDetails = expenseReport.detailSheet()
        try check(expenseDetails.rows.contains(where: { $0.contains("جهة وهمية أ") }) && expenseDetails.rows.allSatisfy({ !$0.contains(where: { $0.hasPrefix("جهة تنفيذ:") }) }), "export omits the added entity prefix")
        try check(expenseDetails.total == expenseReport.total && expenseDetails.amounts == expenseReport.rows.map(\.amount), "expense exports preserve detail amounts and total")
        let expenseFolder = FileManager.default.temporaryDirectory.appendingPathComponent("expense-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: expenseFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: expenseFolder) }
        let expensePDF = expenseFolder.appendingPathComponent("expenses.pdf"), expenseExcel = expenseFolder.appendingPathComponent("expenses.xlsx")
        try PDFReportWriter.write([expenseDetails], to: expensePDF)
        try XLSXWriter.writeWorkbook([(name: "المصروفات", sheet: expenseDetails)], to: expenseExcel)
        let expenseArchive = try Archive(url: expenseExcel, accessMode: .read)
        try check((PDFDocument(url: expensePDF)?.pageCount ?? 0) > 0 && expenseArchive["xl/worksheets/sheet1.xml"] != nil && expenseArchive["xl/worksheets/sheet2.xml"] == nil, "expense PDF and Excel contain expenses only")
        func varianceExample(_ month: String, _ entries: [(String, Double)], missing: Int = 0) -> FundingExpenses {
            FundingExpenses(month: month, rows: entries.enumerated().map { .init(id: $0.offset, title: $0.element.0, amount: $0.element.1) },
                           bankTotal: entries.reduce(0) { $0 + $1.1 }, unclassifiedCount: 0, hasExecutionRows: true,
                           missingNet: missing, missingContractNominal: 0, missingExecutionAmount: 0, contractOverrideStale: false)
        }
        let varianceOld = varianceExample("تشرين الأول 2026", [("أ", 10), ("ب", 100), ("ثابت", 5), ("جهة تنفيذ: قديمة", 2)])
        let varianceNew = varianceExample("تشرين الثاني 2026", [("أ", 30), ("ب", 70), ("ثابت", 5), ("جهة تنفيذ: جديدة", 3)])
        let changed = varianceOld.varianceSheet(to: varianceNew, all: false, previousArchive: false, currentArchive: false)
        try check(changed.amounts == [-30, 20, 3, -2, -9] && changed.rows.map { $0[4] } == ["انخفاض", "زيادة", "ظهرت", "توقفت", ""], "comparison sorts by magnitude and nets all item and entity changes")
        let compareAll = varianceOld.varianceSheet(to: varianceNew, all: true, previousArchive: false, currentArchive: false)
        try check(compareAll.rows.count == changed.rows.count + 1 && compareAll.rows[4][4] == "ثابت", "show all retains unchanged entries")
        let missingMonth = varianceExample("شهر تجريبي", [("أ", 30)], missing: 1)
        let uncertain = varianceOld.varianceSheet(to: missingMonth, all: false, previousArchive: false, currentArchive: false)
        try check(uncertain.title.contains(missingMonth.month) && !uncertain.rows.contains { $0[4] == "توقفت" }, "incomplete month does not assert stopped payment")
        let varianceExcel = expenseFolder.appendingPathComponent("variance.xlsx")
        try XLSXWriter.write(compareAll, to: varianceExcel)
        try PDFReportWriter.write([compareAll], to: expenseFolder.appendingPathComponent("variance.pdf"))
        expenseSummary.bankDeductions = 60
        try check(try FundingExpenses.build(summary: expenseSummary, manual: expenseManual, groups: expenseGroups).difference == 10, "expense discrepancy remains visible")
        expenseSummary.missingExecutionAmount = 1
        expenseSummary.missingNet = 2; expenseSummary.missingContractNominal = 3
        let expenseDraft = try FundingExpenses.build(summary: expenseSummary, manual: expenseManual, groups: expenseGroups)
        try check(expenseDraft.detailSheet().title.contains("بيانات تحتاج مراجعة"), "incomplete expense data is identified")
        let approvalDate = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let approval = FundingApproval.Record(id: UUID(), confirmedAt: approvalDate, snapshot: expenseDraft, sourceRevision: "123|1|2", header: "ترويسة وهمية")
        var approvalLedger = FundingApproval.Ledger(records: [approval])
        let approvalData = try FundingApproval.encoded(approvalLedger)
        let approvalRoundTrip = try FundingApproval.decode(approvalData)
        try check(FundingApproval.latest(in: approvalRoundTrip, month: group.month) == approval, "expense approval preserves the exact incomplete snapshot and source revision")
        let savedDetails = expenseDraft.detailSheet(header: approval.header, archived: true)
        try check(savedDetails.header == approval.header && savedDetails.title.contains("نسخة محفوظة"), "historic expense detail retains its header and source")
        approvalLedger.records.append(.init(id: UUID(), confirmedAt: approvalDate, snapshot: expenseDraft, sourceRevision: "123|1|2", header: "ترويسة وهمية", revokedAt: approvalDate))
        try check(FundingApproval.latest(in: approvalLedger, month: group.month) == nil, "revoking the latest expense approval never revives an older approval")
        do { _ = try FundingApproval.decode(Data("invalid".utf8)); throw Failure(errorDescription: "invalid expense approvals accepted") }
        catch is Failure { throw Failure(errorDescription: "invalid expense approvals accepted") }
        catch { }
        try check(BackupFormat.supports(1) && BackupFormat.supports(6) && !BackupFormat.supports(7) && BackupFormat.supports(8) && BackupFormat.supports(9) && BackupFormat.supports(10) && BackupFormat.supports(11) && BackupFormat.supports(12) && BackupFormat.supports(13) && BackupFormat.supports(14) && BackupFormat.supports(15) && BackupFormat.supports(16) && BackupFormat.supports(17) && !BackupFormat.supports(18) && BackupFormat.exportVersion(for: [:]) == 5 && BackupFormat.exportVersion(for: [ContractOverrides.settingsKey: Data()]) == 6 && BackupFormat.exportVersion(for: [FundingApproval.settingsKey: Data()]) == 8 && BackupFormat.exportVersion(for: [CustomTransferTemplate.settingsKey: Data()]) == 9 && BackupFormat.settingsKeys.contains(CustomTransferTemplate.settingsKey) && BackupFormat.settingsKeys.contains(FundingApproval.settingsKey), "backup versions preserve supported legacy formats")
        try check(BackupFormat.exportVersion(for: [ContractSettlement.key: Data(), BankCSVLibrary.key: Data()]) == 14
                  && BackupFormat.settingsKeys.contains(ContractSettlement.key), "portable contract settlement content version")
        var customTemplate = CustomTransferTemplate()
        customTemplate.title = "قالب وهمي"
        customTemplate.source = .payroll
        customTemplate.sourceName = "بند وهمي"
        customTemplate.body = "المبلغ {{المبلغ}} والحساب {{الحساب}}"
        customTemplate.bodyAlignment = .center
        customTemplate.bodySpacing = .wide
        customTemplate.bodyBold = true
        customTemplate.signatureVerticalOffset = -20
        customTemplate.signatureHorizontalOffset = 15
        customTemplate.attachments = "قائمة أسماء عدد 2"
        let customData = try CustomTransferTemplate.encode([customTemplate])
        try check(try CustomTransferTemplate.decode(customData) == [customTemplate], "custom letter backup roundtrip")
        var builtinTemplate = customTemplate
        builtinTemplate.header = "ترويسة وهمية"; builtinTemplate.number = "عدد وهمي"; builtinTemplate.recipient = "جهة وهمية"; builtinTemplate.subject = "موضوع وهمي"; builtinTemplate.footer = "هامش وهمي"
        builtinTemplate.body = TransferLetterBody.template(for: "food_tax") ?? ""
        builtinTemplate.firstSigner = "عضو وهمي"; builtinTemplate.secondSigner = ""; builtinTemplate.thirdSigner = ""
        var builtinStore = TransferLetterCustomizationStore()
        builtinStore.apply(.init(letterTemplate: builtinTemplate), to: "food_tax")
        try builtinStore.validateUnifiedTemplates()
        let builtinJSON = try JSONEncoder().encode(builtinStore)
        let builtinPropertyList = try PropertyListSerialization.data(fromPropertyList: builtinJSON, format: .binary, options: 0)
        try check(BackupFormat.exportVersion(for: [TransferLetterCustomizationStore.settingsKey: builtinPropertyList]) == 10, "unified templates require compatible backup version")
        try check(try JSONDecoder().decode(TransferLetterCustomizationStore.self, from: builtinJSON).effective(for: "food_tax").letterTemplate == builtinTemplate, "built-in unified template persists")
        var invalidBuiltin = builtinTemplate
        invalidBuiltin.body = invalidBuiltin.body.replacingOccurrences(of: "{{المبلغ}}", with: "")
        var invalidStore = TransferLetterCustomizationStore()
        invalidStore.apply(.init(letterTemplate: invalidBuiltin), to: "food_tax")
        do { try invalidStore.validateUnifiedTemplates(); throw Failure(errorDescription: "missing required accounting field accepted") }
        catch is Failure { throw Failure(errorDescription: "missing required accounting field accepted") } catch { }
        try check(customTemplate.attachmentParagraph == "المرفقات:\nقائمة أسماء عدد ٢", "custom attachment description and digits")
        customTemplate.attachments = "المرفقات: قائمة وهمية\r\nقرص مرفق"
        try check(customTemplate.attachmentParagraph == "المرفقات:\nقائمة وهمية\nقرص مرفق", "attachment label is not duplicated")
        customTemplate.attachments = "  "
        try check(customTemplate.attachmentParagraph == nil, "blank attachments omitted")
        try check(try customTemplate.render(["المبلغ": "1000", "الحساب": "123"]) == "المبلغ 1000 والحساب 123", "custom letter placeholders")
        let formattedBody = CustomTransferTemplate.formatBodyNumbers("المبلغ 1234567 بتاريخ 2026/11/05 والحساب IQ00TEST123456789012345")
        try check(formattedBody == "المبلغ ١,٢٣٤,٥٦٧ بتاريخ ٢٠٢٦/١١/٠٥ والحساب IQ00TEST123456789012345", "custom letter numbers and IBAN preservation")
        try check(CustomTransferTemplate.formatBodyNumbers("مبلغ قدره 5000 دينار في سنة 2026") == "مبلغ قدره ٥,٠٠٠ دينار في سنة ٢٠٢٦", "four-digit amount and year formatting")
        let spacedAccount = "IQ 00 TEST 123456789012345"
        try check(CustomTransferTemplate.formatBodyNumbers("حساب " + spacedAccount) == "حساب " + spacedAccount, "spaced IBAN remains unchanged")
        var legacyTemplate = customTemplate
        legacyTemplate.bodyAlignment = nil; legacyTemplate.bodySpacing = nil; legacyTemplate.bodyBold = nil
        legacyTemplate.signatureVerticalOffset = nil; legacyTemplate.signatureHorizontalOffset = nil
        legacyTemplate.attachments = nil
        try check(try CustomTransferTemplate.decode(CustomTransferTemplate.encode([legacyTemplate])) == [legacyTemplate], "legacy custom letter remains readable")
        var invalidOffsetTemplate = customTemplate
        invalidOffsetTemplate.signatureHorizontalOffset = 31
        do { _ = try CustomTransferTemplate.encode([invalidOffsetTemplate]); throw Failure(errorDescription: "out-of-range signature offset accepted") }
        catch is Failure { throw Failure(errorDescription: "out-of-range signature offset accepted") } catch { }
        let letterSignatures = try CustomTransferTemplate.signatureCells(["صفة أولى\nاسم أول\nمنصب أول", "صفة ثانية\nاسم ثان\nمنصب ثان", "صفة ثالثة\nاسم ثالث\nمنصب ثالث"], date: " / ١٠ / ٢٠٢٦")
        try check(letterSignatures[0] == "صفة أولى\nاسم أول\nمنصب أول\n / ١٠ / ٢٠٢٦" && letterSignatures[2].hasSuffix(" / تشرين الأول / ٢٠٢٦"), "custom signature lines and automatic dates")
        let thirdOnly = try CustomTransferTemplate.signatureCells(["", "", "الثالث"], date: "٢٨ / ١١ / ٢٠٢٦")
        try check(thirdOnly[2].hasSuffix("\n / تشرين الثاني / ٢٠٢٦"), "single third signer leaves day blank")
        let oneSignature = try CustomTransferTemplate.signatureCells(["صفة\nاسم واحد\nمنصب", "", ""], date: " / ١٠ / ٢٠٢٦")
        try check(oneSignature[0].isEmpty && oneSignature[1].isEmpty && oneSignature[2].contains("اسم واحد"), "single signature is placed in left column")
        let twoSignatures = try CustomTransferTemplate.signatureCells(["صفة\nاسم أول\nمنصب", "", "صفة\nاسم ثالث\nمنصب"], date: " / ١٠ / ٢٠٢٦")
        try check(twoSignatures[0].contains("اسم أول") && twoSignatures[1].isEmpty && twoSignatures[2].contains("اسم ثالث"), "two signatures occupy the outside columns")
        do { _ = try CustomTransferTemplate.signatureCells(["", "  ", ""], date: " / ١٠ / ٢٠٢٦"); throw Failure(errorDescription: "empty signatures accepted") }
        catch is Failure { throw Failure(errorDescription: "empty signatures accepted") } catch { }
        try check(try CustomTransferTemplate.signatureCells(["اسم أول", "اسم ثان", "اسم ثالث"], date: " / ١٠ / ٢٠٢٦") == TransferWordGroupDraft.signatureCells(["اسم أول", "اسم ثان", "اسم ثالث"], date: " / ١٠ / ٢٠٢٦", adaptivePDF: true), "legacy signatures retain their titles")
        do { _ = try CustomTransferTemplate.signatureCells(["صفة\nاسم", "اسم ثان", "اسم ثالث"], date: " / ١٠ / ٢٠٢٦"); throw Failure(errorDescription: "incomplete signature accepted") }
        catch is Failure { throw Failure(errorDescription: "incomplete signature accepted") } catch { }
        do { _ = try customTemplate.render(["المبلغ": "1000"]); throw Failure(errorDescription: "missing account accepted") }
        catch is Failure { throw Failure(errorDescription: "missing account accepted") }
        catch { }
        let contractOverride = ContractOverride(total: 1500, nominal: summary.contractNominal, retirement: summary.contractRetirement, count: summary.contractCount, missing: 0)
        let overrideData = try ContractOverrides.setting(nil, month: group.month, value: contractOverride)
        try check(try ContractOverrides.decode(overrideData)[group.month] == contractOverride, "contract override shared JSON roundtrip")
        var adjustedSummary = summary
        adjustedSummary.manualContractOverride = contractOverride
        let adjustedFigures = try TransferLetterFigureRules.make(summary: adjustedSummary, available: columns)
        try check(adjustedSummary.contractContribution == 1500 && adjustedFigures.contractTotal == 1500 && adjustedFigures.contractAdjustment == 99, "manual contract total is shared by bank and letter")
        let adjustedTable = try TransferWordTables.contracts(adjustedFigures)
        try check(adjustedTable.headers == ["مبلغ نسبة ٥٪", "مبلغ نسبة ١٢٪", "التعديل اليدوي", "المجموع"] && adjustedTable.rows[0] == ["200", "1201", "+99", "1500"], "manual difference appears in contract table")
        adjustedSummary.contractNominal += 1
        let staleFigures = try TransferLetterFigureRules.make(summary: adjustedSummary, available: columns)
        try check(adjustedSummary.contractOverrideStale && staleFigures.contractTotal == nil, "changed contract basis requires manual review")
        let futureJSON = Data("{\"شهر وهمي\":{\"total\":1500,\"nominal\":10001,\"retirement\":200,\"count\":1,\"missing\":0,\"future\":\"محفوظ\"}}".utf8)
        let futureEdited = try ContractOverrides.setting(futureJSON, month: "شهر وهمي", value: contractOverride)
        let futureObject = try JSONSerialization.jsonObject(with: futureEdited) as? [String: [String: Any]]
        try check(futureObject?["شهر وهمي"]?["future"] as? String == "محفوظ", "contract adjustment preserves unknown fields")
        let resetData = try ContractOverrides.setting(overrideData, month: group.month, value: nil)
        try check(try ContractOverrides.decode(resetData).isEmpty, "contract override can be reset")
        var wholeContracts = summary
        wholeContracts.contractNominal = 1000
        try check(wholeContracts.contractNominalShare == 120, "whole contract share remains unchanged")
        wholeContracts.contractNominal = 1041
        try check(wholeContracts.contractNominalShare == 125, "124.92 rounds up to a dinar")
        wholeContracts.contractNominal = 1042
        try check(wholeContracts.contractNominalShare == 126, "125.04 rounds up to a dinar")
        wholeContracts.contractNominal = 1125
        try check(wholeContracts.contractNominalShare == 135, "whole dinars are never rounded to tens")
        wholeContracts.contractNominal = 178_723_001
        try check(wholeContracts.contractNominalShare == 21_446_761, "contract share uses precise rounding for large values")
        var missingNominal = summary
        missingNominal.missingContractNominal = 1
        let partialFigures = try TransferLetterFigureRules.make(summary: missingNominal, available: columns)
        try check(partialFigures.contractNominalShare == nil && partialFigures.contractTotal == nil && partialFigures.missingContractNominal == 1, "missing nominal must not become a partial contract total")
        try check(partialFigures.foodCompany == figures.foodCompany && partialFigures.treasuryTotal == figures.treasuryTotal, "missing contract nominal must not block unrelated figures")
        try check(partialFigures.availableContractNominalShare == 1201, "available nominal share preserved for review")
        var reviewedBank = missingNominal
        reviewedBank.contractCount = 2
        let bankApproval = ContractOverride(total: 1550, nominal: reviewedBank.contractNominal, retirement: reviewedBank.contractRetirement,
                                            count: reviewedBank.contractCount, missing: reviewedBank.missingContractNominal)
        let savedApproval = try ContractOverrides.setting(nil, month: reviewedBank.month, value: bankApproval)
        reviewedBank.manualContractOverride = try ContractOverrides.decode(savedApproval)[reviewedBank.month]
        let bankFigures = try TransferLetterFigureRules.make(summary: reviewedBank, available: columns)
        try check(bankFigures.contractTotal == 1550 && bankFigures.contractNominalReviewed && bankFigures.contractAdjustment == 149, "bank approval follows the month into contract letters")
        try check(reviewedBank.reconciliationContractAmount(figures: nil, acceptedMissing: nil, acceptedAmount: nil) == 1550, "bank-approved adjusted amount survives unrelated letter failure")
        reviewedBank.contractRetirement += 1
        try check(reviewedBank.reconciliationContractAmount(figures: bankFigures, acceptedMissing: 1, acceptedAmount: 1401) == nil, "stale bank approval cannot reuse older figures or period approval")
        try check(missingNominal.reconciliationContractAmount(figures: partialFigures, acceptedMissing: 1, acceptedAmount: 1401) == 1401, "legacy reconciliation approval still works")
        var reviewedContracts = partialFigures
        reviewedContracts.contractNominalReviewed = true
        try check(reviewedContracts.contractTotal == 1401 && reviewedContracts.missingContractNominal == 1, "explicit review uses available total and preserves warning")
        let reviewedTable = try TransferWordTables.contracts(reviewedContracts)
        try check(reviewedTable.rows == [["200", "1201", "1401"]] && (try TransferWordValues.payrollAmount(bookID: "contracts", figures: reviewedContracts)) == 1401, "reviewed contract table and total")
        var unavailable = reviewedContracts
        unavailable.availableContractNominalShare = nil
        try check(unavailable.contractTotal == nil, "review cannot invent a missing amount")
        do {
            _ = try TransferWordTables.contracts(unavailable)
            throw Failure(errorDescription: "missing reviewed amount accepted")
        } catch is Failure { throw Failure(errorDescription: "missing reviewed amount accepted") }
        catch { }

        do {
            _ = try await TransferContractsLetter.make(figures: partialFigures, payerIBAN: iban, references: Data())
            throw Failure(errorDescription: "incomplete contract letter accepted")
        } catch is Failure { throw Failure(errorDescription: "incomplete contract letter accepted") }
        catch { }
        var unknownPayment = summary
        unknownPayment.unclassifiedCount = 1
        try check(try TransferLetterFigureRules.make(summary: unknownPayment, available: columns).payrollCash == nil, "unclassified payroll accepted as complete cash")
        try check(TransferPayrollRecipient.health.amount(figures) == 100 && TransferPayrollRecipient.fundFood.amount(figures) == 3000 &&
                  TransferPayrollRecipient.fundDonations.amount(figures) == 200 && TransferPayrollRecipient.sports.amount(figures) == 300, "payroll transfer sources")
        let period = try TransferLetterPeriod("تشرين الأول 2026")
        try check(period.month == 10 && period.year == 2026 && period.signatureDate == " / 10 / 2026", "letter month")
        let cases: [(Int64, String)] = [(0, "صفر دينار"), (1, "دينار واحد"), (2, "ديناران"), (3, "ثلاثة دنانير"), (12, "اثنا عشر دينار"),
                                         (1001, "ألف ودينار واحد"), (2000000, "مليونان دينار"),
                                         (95254, "خمسة وتسعون ألف ومائتان وأربعة وخمسون دينار")]
        for (amount, expected) in cases { try check(try ArabicAmountWords.dinars(amount) == expected, "amount words") }
        let duplicated = TransferEntity(group: group, account: account, category: .rafidain, missingAmounts: 0, duplicateSource: true)
        try check(!TransferRules.issues(duplicated).isEmpty, "duplicate source not flagged")
        let source = [TransferReconcileLine(sourceID: "execution:a", title: "جهة وهمية أ", amount: 100),
                      TransferReconcileLine(sourceID: "execution:b", title: "جهة وهمية ب", amount: 200)]
        try check(TransferReconciliation.check(expected: source, book: source, file: source, target: .grouped).isEmpty, "matching transfers")
        let missing = TransferReconciliation.check(expected: source, book: source, file: [source[0]], target: .grouped)
        try check(missing.contains { $0.kind == .missingEntityInFile && $0.sourceID == "execution:b" }, "missing entity not flagged")
        let changedLines = [source[0], TransferReconcileLine(sourceID: "execution:b", title: "جهة وهمية ب", amount: 199)]
        try check(TransferReconciliation.check(expected: source, book: source, file: changedLines, target: .grouped).contains { $0.kind == .fileAmount }, "changed amount not flagged")
        try check(TransferReconciliation.check(expected: source, book: changedLines, file: source, target: .grouped).contains { $0.kind == .bookAmount }, "book amount not flagged")
        try check(TransferReconciliation.check(expected: source, book: source, file: source + [source[0]], target: .grouped).contains { $0.kind == .duplicateSource }, "duplicate not flagged")
        try check(TransferReconciliation.check(expected: source, book: source, file: nil, target: .grouped).contains { $0.kind == .missingFile }, "missing group file not flagged")
        try check(TransferReconciliation.check(expected: source, book: source, file: nil, target: .individual).isEmpty, "individual letter incorrectly requires CSV")
        try check(TransferReconciliation.check(expected: source, book: nil, file: nil, target: .individual).contains { $0.kind == .missingBook }, "missing individual letter")
        let absentGroup = TransferReconciliation.check(expected: source, book: nil, file: nil, target: .grouped)
        try check(absentGroup.contains { $0.kind == .missingBook } && absentGroup.contains { $0.kind == .missingFile }, "missing group letter and file")
        let employeeRows = [TransferReconcileEmployee(name: "أحمد وهمي", amount: 100), TransferReconcileEmployee(name: "أحمد وهمي", amount: 200)]
        let wrongAmounts = [TransferReconcileEmployee(name: "احمد وهمي", amount: 100), TransferReconcileEmployee(name: "احمد وهمي", amount: 199)]
        let employeeIssues = TransferEmployeeReconciliation.check(expected: employeeRows, book: wrongAmounts, previousCount: 2)
        try check(employeeIssues.contains { $0.kind == .employeeAmounts } && employeeIssues.contains { $0.kind == .countChanged }, "individual names and count")
        let missingEmployee = TransferEmployeeReconciliation.check(expected: employeeRows, book: [wrongAmounts[0]])
        try check(missingEmployee.contains { $0.kind == .employeeCount } && missingEmployee.contains { $0.kind == .employeeNames }, "missing employee row")
        do {
            _ = try TransferLetterFigureRules.make(summary: summary, available: [])
            throw Failure(errorDescription: "missing payroll columns accepted")
        } catch is Failure { throw Failure(errorDescription: "missing payroll columns accepted") }
        catch { }
        let schema = Schema([PayrollMonth.self, Employee.self, Deduction.self, StaffMember.self, ExecutionAccount.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let reviewMonth = "كانون الثاني 2025"
        context.insert(Employee(month: reviewMonth, name: "اسم وهمي ناقص", rank: "عقود", workplace: "قسم وهمي", netSalary: 100))
        context.insert(Employee(month: reviewMonth, name: "اسم وهمي مكتمل", rank: "عقود", workplace: "قسم وهمي", netSalary: 100, details: ["الاسمي": "100"]))
        try context.save()
        let missingRows = try await ContractNominalReviewEngine(modelContainer: container).missing(month: reviewMonth)
        try check(missingRows.count == 1 && missingRows.first?.name == "اسم وهمي ناقص", "identify contract without nominal pay")
        try check(ContractNominalValue.read(details: ["الاسمي": "0"], items: [:]) == 0 && ContractNominalValue.read(details: [:], items: [:]) == nil, "distinguish zero nominal from missing nominal")
        let headers = ["الرعاية الصحية", "صندوق الشهداء", "نشاط رياضي", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال", "الاسمي", "توقيفات تقاعدية", "طريقة الدفع"]
        let values = ["100", "200", "300", "400", "500", "100000", "10001", "200", "كاش"]
        let employee = Employee(month: group.month, name: "موظف وهمي", rank: "عقود", workplace: "قسم وهمي", netSalary: 1000,
                                items: ["الرعاية الصحية": 100, "صندوق الشهداء": 200, "نشاط رياضي": 300, "الضريبة": 400,
                                        "الحماية الاجتماعية": 500, "شركة عراق الجوال": 100000, "الاسمي": 10001, "توقيفات تقاعدية": 200],
                                details: ["طريقة الدفع": "كاش"],
                                rawColumnsData: PayrollColumnSnapshot.encode(headers: headers, values: values))
        context.insert(employee)
        context.insert(Employee(month: group.month, name: "موظف بطاقة وهمي", rank: "موظف", workplace: "قسم وهمي", netSalary: 250,
                                details: ["طريقة الدفع": "بطاقة"]))
        try context.save()
        let engine = TransferLetterFigureEngine(modelContainer: container)
        let actual = try await engine.figures(month: group.month)
        let individualItems = TransferIssuance.payrollLines(actual)
        try check(Set(individualItems.map(\.id)).count == individualItems.count && individualItems.allSatisfy { $0.amount > 0 }, "individual payroll items are distinct")
        context.insert(Employee(month: group.month, name: "صفر وهمي", rank: "موظف", workplace: "قسم وهمي", netSalary: 0, details: ["طريقة الدفع": "كاش"]))
        try context.save()
        let cashList = try await TransferCashListEngine(modelContainer: container).list(month: group.month)
        try check(actual.treasuryTotal == 900 && actual.foodCompany == 95254 && actual.contractTotal == 1401 && actual.payrollCash == 1000 && cashList.total == 1000 && cashList.employees.count == 1 && cashList.employees.allSatisfy({ $0.amount > 0 }), "payroll data integration")
        @MainActor func checkCashLists() async throws {
            let compactRows = (1...36).map { i in TransferCashEmployee(id: i, name: "منتسب وهمي \(i)", rank: "موظف", workplace: "قسم تجريبي", amount: 1000) }
            let compactList = TransferCashList(month: group.month, employees: compactRows)
            let compactPDF = try await TransferCashListPDF.make(compactList)
            defer { try? FileManager.default.removeItem(at: compactPDF.deletingLastPathComponent()) }
            try check(PDFDocument(url: compactPDF)?.pageCount == 1 && compactList.total == 36000, "compact cash list fits one page")
            let longRow = TransferCashEmployee(id: 1, name: "اسم منتسب وهمي طويل لاختبار التفاف النص بالكامل", rank: "موظف", workplace: "دائرة وهمية طويلة لاختبار التفاف محل العمل داخل الجدول", amount: 1000)
            let longCashPDF = try await TransferCashListPDF.make(TransferCashList(month: group.month, employees: [longRow]))
            defer { try? FileManager.default.removeItem(at: longCashPDF.deletingLastPathComponent()) }
            try check(PDFDocument(url: longCashPDF)?.pageCount == 1, "long cash list cells")
            let syntheticRows = (1...80).map { i in TransferCashEmployee(id: i, name: "منتسب وهمي \(i)", rank: "موظف", workplace: "قسم تجريبي", amount: 1000) }
            let syntheticList = TransferCashList(month: group.month, employees: syntheticRows)
            let cashPDF = try await TransferCashListPDF.make(syntheticList)
            defer { try? FileManager.default.removeItem(at: cashPDF.deletingLastPathComponent()) }
            guard let pdf = PDFDocument(url: cashPDF) else { throw Failure(errorDescription: "cash list PDF unreadable") }
            try check(pdf.pageCount >= 2 && syntheticList.total == 80000, "cash list PDF pagination")
            let incompleteList = TransferCashList(month: group.month, employees: [TransferCashEmployee(id: 1, name: "موظف وهمي", rank: "", workplace: "قسم وهمي", amount: 1000)])
            do {
                _ = try await TransferCashListPDF.make(incompleteList)
                throw Failure(errorDescription: "cash list missing rank accepted")
            } catch is Failure { throw Failure(errorDescription: "cash list missing rank accepted") }
            catch { }
            let zeroCashList = TransferCashList(month: group.month, employees: [TransferCashEmployee(id: 1, name: "منتسب وهمي", rank: "موظف", workplace: "قسم وهمي", amount: 0)])
            do {
                _ = try await TransferCashListPDF.make(zeroCashList)
                throw Failure(errorDescription: "zero cash row accepted")
            } catch is Failure { throw Failure(errorDescription: "zero cash row accepted") }
            catch { }
            let fakeLetterURL = FileManager.default.temporaryDirectory.appendingPathComponent("cash-letter-test-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: fakeLetterURL) }
            let fakeLetterPDF = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { context in
                context.beginPage()
                ("Synthetic letter" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            }
            try fakeLetterPDF.write(to: fakeLetterURL)
            let combined = try await TransferCashLetterPackage.make(letter: fakeLetterURL, list: cashList, figures: actual)
            defer { try? FileManager.default.removeItem(at: combined.deletingLastPathComponent()) }
            try check(PDFDocument(url: combined)?.pageCount == 2, "cash letter appendix")
            do {
                _ = try await TransferCashLetterPackage.make(letter: fakeLetterURL, list: syntheticList, figures: actual)
                throw Failure(errorDescription: "cash appendix total mismatch accepted")
            } catch is Failure { throw Failure(errorDescription: "cash appendix total mismatch accepted") }
            catch { }
            var broken = values
            broken[0] = "100 خطأ"
            employee.rawColumnsData = PayrollColumnSnapshot.encode(headers: headers, values: broken)
            try context.save()
            do {
                _ = try await TransferLetterFigureEngine(modelContainer: container).figures(month: group.month)
                throw Failure(errorDescription: "invalid payroll cell accepted")
            } catch is Failure { throw Failure(errorDescription: "invalid payroll cell accepted") }
            catch { }
            context.insert(Employee(month: group.month, name: "موظف غير مصنف وهمي", rank: "موظف", workplace: "قسم وهمي", netSalary: 300))
            try context.save()
            do {
                _ = try await TransferCashListEngine(modelContainer: container).list(month: group.month)
                throw Failure(errorDescription: "unknown payment accepted")
            } catch is Failure { throw Failure(errorDescription: "unknown payment accepted") }
            catch { }
        }
        try await checkCashLists()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("word-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("word"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("<types/>".utf8).write(to: root.appendingPathComponent("[Content_Types].xml"))
        let templateXML = "<document xmlns:w=\"urn:word-test\"><text>{{AMOUNT}}</text><text>{{MONTH}}</text><w:tbl><w:tr><w:tc><w:p><w:r><w:t>{{ROW_NAME}}</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>{{ROW_AMOUNT}}</w:t></w:r></w:p></w:tc></w:tr></w:tbl></document>"
        try Data(templateXML.utf8).write(to: root.appendingPathComponent("word/document.xml"))
        let input = root.appendingPathComponent("template.docx"), output = root.appendingPathComponent("result.docx")
        let template = try Archive(url: input, accessMode: .create)
        try template.addEntry(with: "[Content_Types].xml", relativeTo: root, compressionMethod: .deflate)
        try template.addEntry(with: "word/document.xml", relativeTo: root, compressionMethod: .deflate)
        let wordRows = [["ROW_NAME": "شخص تجريبي أ", "ROW_AMOUNT": "100"], ["ROW_NAME": "شخص تجريبي ب", "ROW_AMOUNT": "200"]]
        try TransferWordTemplate.render(template: input, destination: output, fields: ["AMOUNT": "1 & 2", "MONTH": "تشرين الأول"], tableRows: wordRows)
        let result = try Archive(url: output, accessMode: .read)
        guard let document = result["word/document.xml"] else { throw Failure(errorDescription: "word document missing") }
        var xml = Data()
        _ = try result.extract(document) { xml.append($0) }
        let xmlText = String(decoding: xml, as: UTF8.self)
        try check(xmlText.contains("1 &amp; 2") && xmlText.contains("تشرين الأول") && xmlText.contains("شخص تجريبي أ") && xmlText.contains("شخص تجريبي ب") && !xmlText.contains("{{"), "word template fields and table")
        do {
            try TransferWordTemplate.render(template: input, destination: root.appendingPathComponent("bad.docx"), fields: ["AMOUNT": "1"], tableRows: wordRows)
            throw Failure(errorDescription: "incomplete template accepted")
        } catch is Failure { throw Failure(errorDescription: "incomplete template accepted") }
        catch { }
        let invalidWord = root.appendingPathComponent("invalid-xml.docx")
        do {
            try TransferWordTemplate.render(template: input, destination: invalidWord,
                fields: ["AMOUNT": "\u{FFFF}", "MONTH": "تشرين الأول"], tableRows: wordRows)
            throw Failure(errorDescription: "invalid XML character accepted")
        } catch is Failure { throw Failure(errorDescription: "invalid XML character accepted") }
        catch { }
        try check(!FileManager.default.fileExists(atPath: invalidWord.path), "invalid Word file not published")
        // Word قد يقسم علامة الحقل بين مقطعين؛ لا يجوز تصديرها كنص ظاهر في الكتاب.
        let splitRoot = root.appendingPathComponent("split", isDirectory: true)
        try FileManager.default.createDirectory(at: splitRoot.appendingPathComponent("word"), withIntermediateDirectories: true)
        try Data("<types/>".utf8).write(to: splitRoot.appendingPathComponent("[Content_Types].xml"))
        let splitXML = "<document xmlns:w=\"urn:word-test\"><w:p><w:r><w:t>{{AMOUNT}}</w:t></w:r><w:r><w:t>{{MIS</w:t></w:r><w:r><w:t>SING}}</w:t></w:r></w:p></document>"
        try Data(splitXML.utf8).write(to: splitRoot.appendingPathComponent("word/document.xml"))
        let splitInput = root.appendingPathComponent("split.docx")
        let splitArchive = try Archive(url: splitInput, accessMode: .create)
        try splitArchive.addEntry(with: "[Content_Types].xml", relativeTo: splitRoot, compressionMethod: .deflate)
        try splitArchive.addEntry(with: "word/document.xml", relativeTo: splitRoot, compressionMethod: .deflate)
        let splitOutput = root.appendingPathComponent("split-output.docx")
        do {
            try TransferWordTemplate.render(template: splitInput, destination: splitOutput, fields: ["AMOUNT": "100"])
            throw Failure(errorDescription: "split Word placeholder accepted")
        } catch is Failure { throw Failure(errorDescription: "split Word placeholder accepted") }
        catch { }
        try check(!FileManager.default.fileExists(atPath: splitOutput.path), "split placeholder file not published")
        let linesRoot = root.appendingPathComponent("lines", isDirectory: true)
        try FileManager.default.createDirectory(at: linesRoot.appendingPathComponent("word"), withIntermediateDirectories: true)
        try Data("<types/>".utf8).write(to: linesRoot.appendingPathComponent("[Content_Types].xml"))
        let linesXML = "<document xmlns:w=\"urn:word-test\"><w:p><w:r><w:t>{{HEADER}}</w:t></w:r></w:p></document>"
        try Data(linesXML.utf8).write(to: linesRoot.appendingPathComponent("word/document.xml"))
        let linesInput = root.appendingPathComponent("lines.docx"), linesOutput = root.appendingPathComponent("lines-output.docx")
        let linesArchive = try Archive(url: linesInput, accessMode: .create)
        try linesArchive.addEntry(with: "[Content_Types].xml", relativeTo: linesRoot, compressionMethod: .deflate)
        try linesArchive.addEntry(with: "word/document.xml", relativeTo: linesRoot, compressionMethod: .deflate)
        try TransferWordTemplate.render(template: linesInput, destination: linesOutput, fields: ["HEADER": "سطر أول\nسطر ثانٍ"])
        let linesResult = try Archive(url: linesOutput, accessMode: .read)
        guard let linesDocument = linesResult["word/document.xml"] else { throw Failure(errorDescription: "Word multiline document missing") }
        var linesData = Data()
        _ = try linesResult.extract(linesDocument) { linesData.append($0) }
        try check(String(decoding: linesData, as: UTF8.self).contains("</w:t><w:br/><w:t xml:space=\"preserve\">"), "Word multiline field")
        let referencesDir = root.appendingPathComponent("templates", isDirectory: true)
        try FileManager.default.createDirectory(at: referencesDir, withIntermediateDirectories: true)
        let singlePDF = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595.3, height: 841.9)).pdfData { $0.beginPage() }
        let groupPDF = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595.3, height: 841.9)).pdfData { $0.beginPage(); $0.beginPage() }
        var records: [TransferReferenceManifest.Template] = []
        for (id, count) in TransferReferencePack.expected {
            let contents = count == 2 ? groupPDF : singlePDF
            let path = "templates/\(id).pdf"
            try contents.write(to: root.appendingPathComponent(path))
            let digest = SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
            records.append(.init(id: id, path: path, sha256: digest, pages: count))
        }
        let manifest = TransferReferenceManifest(version: 1, templates: records)
        try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("manifest.json"))
        let package = root.appendingPathComponent("references.zip")
        let archive = try Archive(url: package, accessMode: .create)
        try archive.addEntry(with: "manifest.json", relativeTo: root, compressionMethod: .deflate)
        for record in records { try archive.addEntry(with: record.path, relativeTo: root, compressionMethod: .deflate) }
        try check(try TransferReferencePack.validate(package).templates.count == 11, "reference package")
        try check(try TransferReferencePack.validateData(Data(contentsOf: package)).templates.count == 11, "backup reference package")
        let serialized = try PropertyListSerialization.data(fromPropertyList: Data(contentsOf: package), format: .binary, options: 0)
        guard let restoredData = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw Failure(errorDescription: "backup reference encoding") }
        try check(try TransferReferencePack.validateData(restoredData).templates.count == 11, "backup reference roundtrip")
        let digitRenderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let digitPDF = digitRenderer.pdfData { context in
            context.beginPage()
            ("0123456789" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 10)])
        }
        let digitGlyphs = try TransferMonthDigits.extract(from: digitPDF)
        try check(digitGlyphs.count == 10 && digitGlyphs.allSatisfy { !$0.png.isEmpty && $0.width > 0 && $0.height > 0 }, "month digit glyphs")
        let digitPath = "templates/\(TransferReferencePack.digitTemplateID).pdf"
        try digitPDF.write(to: root.appendingPathComponent(digitPath))
        let digitDigest = SHA256.hash(data: digitPDF).map { String(format: "%02x", $0) }.joined()
        let versionTwoRecords = records + [.init(id: TransferReferencePack.digitTemplateID, path: digitPath, sha256: digitDigest, pages: 1)]
        try JSONEncoder().encode(TransferReferenceManifest(version: 2, templates: versionTwoRecords)).write(to: root.appendingPathComponent("manifest.json"))
        let secondPackage = root.appendingPathComponent("references-v2.zip")
        let secondArchive = try Archive(url: secondPackage, accessMode: .create)
        try secondArchive.addEntry(with: "manifest.json", relativeTo: root, compressionMethod: .deflate)
        for record in versionTwoRecords { try secondArchive.addEntry(with: record.path, relativeTo: root, compressionMethod: .deflate) }
        try check(try TransferReferencePack.validateData(Data(contentsOf: secondPackage)).templates.count == 12, "digit reference package")
        let selectedReferences = try TransferReferencePack.load(["food_company", TransferReferencePack.digitTemplateID], from: Data(contentsOf: secondPackage))
        try check(selectedReferences.count == 2 && selectedReferences[TransferReferencePack.digitTemplateID] == digitPDF, "reference selection")
        // مرجع وهمي بالأبعاد نفسها لاختبار خط الكتاب كاملاً دون استخدام بيانات المالك.
        let numberCases: [(String, CGRect)] = [
            ("food_company", CGRect(x: 92.5, y: 151.6, width: 51.6, height: 22.2)),
            ("tax_social", CGRect(x: 92.5, y: 151.6, width: 51.6, height: 22.2)),
            ("contracts", CGRect(x: 121.2, y: 151.6, width: 51.5, height: 22.2)),
            ("rafidain_anbar", CGRect(x: 87.6, y: 151.6, width: 53.4, height: 22.2)),
            ("water", CGRect(x: 92.5, y: 151.6, width: 51.6, height: 22.2)),
            ("housing", CGRect(x: 95.3, y: 151.6, width: 51.5, height: 22.2)),
            ("ramadi", CGRect(x: 121.2, y: 151.6, width: 51.5, height: 22.2)),
            ("rafidain_group", CGRect(x: 64.8, y: 160, width: 58.4, height: 20.4)),
            ("other_banks_group", CGRect(x: 64.8, y: 160, width: 58.4, height: 20.4)),
            ("cash_salary", CGRect(x: 92.5, y: 151.6, width: 51.6, height: 22.2)),
            ("food_tax", CGRect(x: 92.5, y: 151.6, width: 51.6, height: 22.2))
        ]
        for (id, rect) in numberCases {
            try TransferPDFNumberField.ensurePreserved(id: id, masks: [CGRect(x: 300, y: 300, width: 40, height: 20)])
            do {
                try TransferPDFNumberField.ensurePreserved(id: id, masks: [rect])
                throw Failure(errorDescription: "number field removal accepted")
            } catch is Failure { throw Failure(errorDescription: "number field removal accepted") }
            catch { }
        }
        do {
            try TransferPDFNumberField.ensurePreserved(id: "unknown", masks: [])
            throw Failure(errorDescription: "unknown number field accepted")
        } catch is Failure { throw Failure(errorDescription: "unknown number field accepted") }
        catch { }
        let fakeLetter = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595.3, height: 841.9)).pdfData { context in
            context.beginPage()
            let regular = UIFont(name: "TimesNewRomanPSMT", size: 14.04) ?? ReportFont.regular(14.04)
            let bold = UIFont(name: "TimesNewRomanPS-BoldMT", size: 16) ?? ReportFont.bold(16)
            PDFText.draw("1/22", in: CGRect(x: 92.5, y: 151.6, width: 51.6, height: 22.2), font: ReportFont.bold(12), align: .right)
            PDFText.draw("100,000", in: CGRect(x: 298.61, y: 317.41, width: 105.02, height: 17.79), font: ReportFont.bold(16), align: .right)
            PDFText.draw("مبلغ وهمي", in: CGRect(x: 149.71, y: 319.34, width: 128.87, height: 15.54), font: regular, align: .right)
            PDFText.draw("دينار", in: CGRect(x: 266.05, y: 335.78, width: 294.99, height: 15.54), font: regular, align: .right)
            let yearBoxes = [CGRect(x: 35.52, y: 180.60, width: 33.63, height: 16.73), CGRect(x: 428.47, y: 416.30, width: 31.65, height: 15.54), CGRect(x: 468.46, y: 675.64, width: 35.97, height: 17.67), CGRect(x: 312.05, y: 675.64, width: 35.97, height: 17.67), CGRect(x: 94.22, y: 675.42, width: 36.06, height: 17.79)]
            let yearFonts = [ReportFont.bold(15), UIFont(name: "TimesNewRomanPS-BoldMT", size: 14.04) ?? ReportFont.bold(14.04), bold, bold, ReportFont.bold(16)]
            for (box, font) in zip(yearBoxes, yearFonts) { PDFText.draw("2026", in: box, font: font, align: .right) }
            for box in [CGRect(x: 82.94, y: 178.27, width: 15.16, height: 21.65), CGRect(x: 512.86, y: 675.64, width: 17.97, height: 17.67), CGRect(x: 356.59, y: 675.64, width: 17.97, height: 17.67)] { PDFText.draw("10", in: box, font: bold, align: .right) }
            PDFText.draw("شهر", in: CGRect(x: 471.10, y: 416.30, width: 55.86, height: 15.54), font: regular, align: .right)
            PDFText.draw("أول", in: CGRect(x: 172.94, y: 675.64, width: 33.93, height: 17.67), font: bold, align: .right)
            PDFText.draw("شهر", in: CGRect(x: 143.31, y: 675.64, width: 25.61, height: 17.67), font: bold, align: .right)
            PDFText.draw(iban, in: CGRect(x: 384, y: 350, width: 175, height: 19), font: ReportFont.regular(10), align: .right)
        }
        let signaturePDF = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595.3, height: 841.9)).pdfData { context in
            context.beginPage()
            let boxes = [CGRect(x: 452.260, y: 638.770, width: 94.289, height: 17.668), CGRect(x: 295.610, y: 638.770, width: 98.711, height: 17.668), CGRect(x: 86.304, y: 638.666, width: 131.669, height: 17.795)]
            for box in boxes { PDFText.draw("اسم وهمي", in: box, font: ReportFont.bold(14), align: .center) }
            PDFText.draw("ترويسة وهمية", in: CGRect(x: 28, y: 23.3, width: 192, height: 17.7), font: ReportFont.bold(14), align: .center)
            PDFText.draw("هامش وهمي", in: CGRect(x: 28, y: 773.5, width: 533, height: 13.3), font: ReportFont.bold(11), align: .right)
        }
        guard let signaturePage = PDFDocument(data: signaturePDF)?.page(at: 0) else { throw Failure(errorDescription: "signature reference unavailable") }
        let signatureChanges = TransferLetterCustomization(committeeFirst: "اسم تجريبي", committeeSecond: "اسم ثان", committeeThird: "")
        let preparedSignatures = try TransferPDFCustomization.prepare(id: "food_company", custom: signatureChanges, page: signaturePage, height: 841.9)
        try check(preparedSignatures.masks.count == 3 && preparedSignatures.flows.count == 2, "committee name masks and clear")
        let blockChanges = TransferLetterCustomization(header: "سطر تجريبي\nسطر ثان", footer: "هامش تجريبي")
        let blocks = try TransferPDFCustomization.prepare(id: "food_company", custom: blockChanges, page: signaturePage, height: 841.9)
        try check(blocks.masks.count == 2 && blocks.flows.count == 3, "header and footer customization")
        do {
            _ = try TransferPDFCustomization.prepare(id: "food_company", custom: TransferLetterCustomization(header: "1\n2\n3\n4\n5\n6"), page: signaturePage, height: 841.9)
            throw Failure(errorDescription: "oversized header accepted")
        } catch is Failure { throw Failure(errorDescription: "oversized header accepted") }
        catch { }
        let fakeCompanyPath = "templates/food_company.pdf"
        try fakeLetter.write(to: root.appendingPathComponent(fakeCompanyPath))
        let fakeCompanyDigest = SHA256.hash(data: fakeLetter).map { String(format: "%02x", $0) }.joined()
        let fakeCompanyRecords = versionTwoRecords.map { record in
            record.id == "food_company" ? TransferReferenceManifest.Template(id: record.id, path: record.path, sha256: fakeCompanyDigest, pages: 1) : record
        }
        try JSONEncoder().encode(TransferReferenceManifest(version: 2, templates: fakeCompanyRecords)).write(to: root.appendingPathComponent("manifest.json"))
        let fakeCompanyPackage = root.appendingPathComponent("fake-company.zip")
        let fakeCompanyArchive = try Archive(url: fakeCompanyPackage, accessMode: .create)
        try fakeCompanyArchive.addEntry(with: "manifest.json", relativeTo: root, compressionMethod: .deflate)
        for record in fakeCompanyRecords { try fakeCompanyArchive.addEntry(with: record.path, relativeTo: root, compressionMethod: .deflate) }
        @MainActor func checkLetterOutput() async throws {
            let companyOutput = try await TransferCompanyLetter.make(figures: figures, payerIBAN: iban, references: Data(contentsOf: fakeCompanyPackage))
            defer { try? FileManager.default.removeItem(at: companyOutput.deletingLastPathComponent()) }
            guard let companyDoc = PDFDocument(url: companyOutput), let outputText = companyDoc.page(at: 0)?.string else { throw Failure(errorDescription: "company PDF unreadable") }
            let companyDigits = ArabicText.latinDigits(outputText).filter { $0.isASCII && $0.isNumber }
            try check(companyDoc.pageCount == 1 && companyDigits.contains("95254") && !companyDigits.contains("100000"), "company PDF source and amount")
            let fakeCashPDF = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595.3, height: 841.9)).pdfData { context in
                context.beginPage()
                let regular = UIFont(name: "TimesNewRomanPSMT", size: 14.04) ?? ReportFont.regular(14.04)
                let bold = UIFont(name: "TimesNewRomanPS-BoldMT", size: 16) ?? ReportFont.bold(16)
                PDFText.draw("1/22", in: CGRect(x: 92.5, y: 151.6, width: 51.6, height: 22.2), font: ReportFont.bold(12), align: .right)
                PDFText.draw("100,000", in: CGRect(x: 355.27, y: 317.344, width: 72.166, height: 15.654), font: ReportFont.bold(14.04), align: .right)
                PDFText.draw("مبلغ وهمي", in: CGRect(x: 168.122, y: 317.54, width: 167.244, height: 15.543), font: regular, align: .right)
                PDFText.draw("دينار", in: CGRect(x: 289.25, y: 333.62, width: 271.846, height: 15.543), font: regular, align: .right)
                let boxes = [CGRect(x: 35.52, y: 180.605, width: 33.654, height: 16.725), CGRect(x: 40.2, y: 381.86, width: 31.52, height: 15.543), CGRect(x: 468.46, y: 666.76, width: 35.97, height: 17.667), CGRect(x: 312.05, y: 666.76, width: 35.99, height: 17.667), CGRect(x: 94.224, y: 666.656, width: 36.086, height: 17.796)]
                let fonts = [ReportFont.bold(15), UIFont(name: "TimesNewRomanPS-BoldMT", size: 14.04) ?? ReportFont.bold(14.04), bold, bold, ReportFont.bold(16)]
                for (box, font) in zip(boxes, fonts) { PDFText.draw("2026", in: box, font: font, align: .right) }
                for box in [CGRect(x: 82.944, y: 178.268, width: 15.156, height: 21.654), CGRect(x: 512.86, y: 666.76, width: 17.97, height: 17.667), CGRect(x: 356.59, y: 666.76, width: 17.97, height: 17.667)] { PDFText.draw("10", in: box, font: bold, align: .right) }
                PDFText.draw("شهر وهمي", in: CGRect(x: 85.704, y: 381.86, width: 66.351, height: 15.543), font: regular, align: .right)
                PDFText.draw("شهر وهمي", in: CGRect(x: 143.308, y: 666.88, width: 63.563, height: 17.667), font: bold, align: .right)
                PDFText.draw(iban, in: CGRect(x: 385.99, y: 349.70, width: 170.59, height: 15.55), font: ReportFont.regular(10), align: .right)
            }
            let fakeCashPath = "templates/cash_salary.pdf"
            try fakeCashPDF.write(to: root.appendingPathComponent(fakeCashPath))
            let fakeCashDigest = SHA256.hash(data: fakeCashPDF).map { String(format: "%02x", $0) }.joined()
            let fakeCashRecords = fakeCompanyRecords.map { record in
                record.id == "cash_salary" ? TransferReferenceManifest.Template(id: record.id, path: record.path, sha256: fakeCashDigest, pages: 1) : record
            }
            try JSONEncoder().encode(TransferReferenceManifest(version: 2, templates: fakeCashRecords)).write(to: root.appendingPathComponent("manifest.json"))
            let fakeCashPackage = root.appendingPathComponent("fake-cash.zip")
            let fakeCashArchive = try Archive(url: fakeCashPackage, accessMode: .create)
            try fakeCashArchive.addEntry(with: "manifest.json", relativeTo: root, compressionMethod: .deflate)
            for record in fakeCashRecords { try fakeCashArchive.addEntry(with: record.path, relativeTo: root, compressionMethod: .deflate) }
            let cashLetter = try await TransferCashLetter.makeWithList(figures: actual, list: cashList, payerIBAN: iban, references: Data(contentsOf: fakeCashPackage))
            defer { try? FileManager.default.removeItem(at: cashLetter.deletingLastPathComponent()) }
            guard let cashLetterDoc = PDFDocument(url: cashLetter), let cashLetterText = cashLetterDoc.page(at: 0)?.string else { throw Failure(errorDescription: "cash letter unreadable") }
            let cashDigits = ArabicText.latinDigits(cashLetterText).filter { $0.isASCII && $0.isNumber }
            try check(cashLetterDoc.pageCount == 2 && cashDigits.contains("1000") && !cashDigits.contains("100000"), "cash letter and appendix")
            let blankPDF = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595.3, height: 841.9)).pdfData { context in
                context.beginPage()
                ("Static heading" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            }
            let slot = TransferPDFTextSlot(rect: CGRect(x: 45, y: 100, width: 160, height: 28), fontName: ReportFont.regular(12).fontName, fontSize: 12, alignment: .right)
            var invalidFontSlot = slot
            invalidFontSlot.privateFontData = Data("invalid font".utf8)
            invalidFontSlot.privateFontStyle = .bold
            do {
                _ = try await TransferPDFOverlay.make(blankReference: blankPDF, flows: [TransferPDFTextFlow(value: "ترويسة تجريبية", slots: [invalidFontSlot])])
                throw Failure(errorDescription: "invalid private font accepted by PDF overlay")
            } catch is Failure { throw Failure(errorDescription: "invalid private font accepted by PDF overlay") }
            catch { }
            let monthSlot = TransferPDFMonthSlot(rect: CGRect(x: 230, y: 100, width: 35, height: 30), month: 10, glyphs: digitGlyphs)
            let composed = try await TransferPDFOverlay.make(blankReference: blankPDF, flows: [TransferPDFTextFlow(value: "123456", slots: [slot], verifyNumericOutput: true)], months: [monthSlot])
            defer { try? FileManager.default.removeItem(at: composed.deletingLastPathComponent()) }
            guard let composedDoc = PDFDocument(url: composed), let composedText = composedDoc.page(at: 0)?.string else { throw Failure(errorDescription: "composed PDF missing") }
            try check(composedDoc.pageCount == 1 && composedText.contains("123456"), "PDF overlay")
            try TransferPDFPageProof.verify(sources: [composedDoc], result: composed)
            do {
                _ = try await TransferPDFOverlay.make(blankReference: blankPDF, flows: [TransferPDFTextFlow(value: "123ABC", slots: [slot], verifyNumericOutput: true)])
                throw Failure(errorDescription: "non-numeric amount accepted")
            } catch is Failure { throw Failure(errorDescription: "non-numeric amount accepted") }
            catch { }
            do {
                guard let other = PDFDocument(data: blankPDF) else { throw Failure(errorDescription: "blank PDF unreadable") }
                try TransferPDFPageProof.verify(sources: [other], result: composed)
                throw Failure(errorDescription: "changed merged page accepted")
            } catch is Failure { throw Failure(errorDescription: "changed merged page accepted") }
            catch { }
            let occupiedPDF = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595.3, height: 841.9)).pdfData { context in
                context.beginPage()
                ("OLD" as NSString).draw(at: CGPoint(x: 55, y: 104), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            }
            do {
                _ = try await TransferPDFOverlay.make(blankReference: occupiedPDF, flows: [TransferPDFTextFlow(value: "123456", slots: [slot])])
                throw Failure(errorDescription: "old PDF field was not rejected")
            } catch is Failure { throw Failure(errorDescription: "old PDF field was not rejected") }
            catch { }
            let occupiedHash = SHA256.hash(data: occupiedPDF).map { String(format: "%02x", $0) }.joined()
            let preparedBackground = try await TransferPDFBackground.make(reference: occupiedPDF, sha256: occupiedHash, pageIndex: 0,
                                                                           masks: [CGRect(x: 45, y: 100, width: 160, height: 28)])
            guard let preparedDocument = PDFDocument(data: preparedBackground) else { throw Failure(errorDescription: "prepared background unreadable") }
            try check(!(preparedDocument.page(at: 0)?.string ?? "").contains("OLD"), "old field survived in PDF text")
            do {
                _ = try await TransferPDFBackground.make(reference: occupiedPDF, sha256: String(repeating: "0", count: 64), pageIndex: 0,
                                                          masks: [CGRect(x: 45, y: 100, width: 160, height: 28)])
                throw Failure(errorDescription: "wrong template hash accepted")
            } catch is Failure { throw Failure(errorDescription: "wrong template hash accepted") }
            catch { }
            do {
                _ = try await TransferPDFOverlay.make(blankReference: blankPDF, flows: [TransferPDFTextFlow(value: String(repeating: "1234567890", count: 100), slots: [slot])])
                throw Failure(errorDescription: "overflowing PDF field accepted")
            } catch is Failure { throw Failure(errorDescription: "overflowing PDF field accepted") }
            catch { }
            do {
                _ = try await TransferPDFOverlay.make(blankReference: blankPDF, flows: [TransferPDFTextFlow(value: String(repeating: "1234567890", count: 100), slots: [slot], fieldName: "حقل تجريبي")])
                throw Failure(errorDescription: "labeled overflowing PDF field accepted")
            } catch let failure as TransferPDFOverlay.Failure {
                guard case .fieldDoesNotFit(let field) = failure, field == "حقل تجريبي" else { throw Failure(errorDescription: "wrong overflow diagnostic") }
            }
        }
        try await checkLetterOutput()
        var badRecords = records
        badRecords[0] = .init(id: records[0].id, path: records[0].path, sha256: String(repeating: "0", count: 64), pages: records[0].pages)
        try JSONEncoder().encode(TransferReferenceManifest(version: 1, templates: badRecords)).write(to: root.appendingPathComponent("manifest.json"))
        let badPackage = root.appendingPathComponent("bad-references.zip")
        let badArchive = try Archive(url: badPackage, accessMode: .create)
        try badArchive.addEntry(with: "manifest.json", relativeTo: root, compressionMethod: .deflate)
        for record in records { try badArchive.addEntry(with: record.path, relativeTo: root, compressionMethod: .deflate) }
        do {
            _ = try TransferReferencePack.validateData(Data(contentsOf: badPackage))
            throw Failure(errorDescription: "damaged template package accepted")
        } catch is Failure { throw Failure(errorDescription: "damaged template package accepted") }
        catch { }
        return "transferFiles=ok encoding=ok classification=ok references=ok validation=ok letterFigures=ok wordTemplate=ok referencePack=ok companyLetter=ok"
    }
}
#endif
