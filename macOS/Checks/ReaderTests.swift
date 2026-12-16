import Foundation
import CryptoKit

@main
enum ReaderTests {
    static func main() async throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        func file(_ name: String) -> URL { folder.appendingPathComponent(name + ".zip") }
        let before = try Data(contentsOf: file("valid"))
        let snapshot = try PayrollSnapshot.open(file("valid"))
        let after = try Data(contentsOf: file("valid"))
        precondition(before == after)
        precondition(snapshot.months.first == "تشرين الثاني 2026" && snapshot.months.count == 4)
        let salaries = try snapshot.filter(month: snapshot.months[0], kind: .salary, query: "ادَم")
        precondition(salaries.count == 1 && salaries[0].amount == 100000)
        let results = try snapshot.filter(month: snapshot.months[0], kind: .deduction, query: "١٧٠")
        precondition(results.count == 1 && results[0].amount == 13000)
        let agency = try snapshot.filter(month: snapshot.months[0], kind: .deduction, query: "الافق")
        precondition(agency.count == 6)
        let current = snapshot.months[0]
        // PayrollAnalysis.Summarize and Groups count active rows and distinct people separately.
        func cut(_ id:Int,_ name:String,_ value:Double?,_ note:String="") -> PayrollSnapshot.Row {
            .init(id:id,name:name,rank:"",place:"جهة",note:note,amount:value,search:"")
        }
        let inactive="⟦حالة الاستقطاع:مُوقوف⟧"
        let cuts=[cut(0,"أحمد علي",0.1),cut(1,"احمدعلي",0.2,inactive),cut(2,"مثال",nil,inactive),
                  cut(3,"مثال",nil,"⟦حالة الاستقطاع:هارب⟧"),cut(4,"مثال",nil,"⟦حالة الاستقطاع:محكوم⟧")]
        let totals=MonthStats.deductions(cuts)
        precondition(totals.storedCount==5 && totals.count==2 && totals.missing==0 && totals.total==Decimal(3)/10)
        let mixed=PayrollSnapshot(months:[current],records:[.deduction:[current:cuts]],extra:MacLibrary(),stats:[.deduction:[current:totals]])
        let grouped=try mixed.report(.agencies,month:current,compare:"",query:"")
        precondition(grouped.count==1 && grouped.first?.second=="1" && grouped.first?.value==totals.total)
        let detail=try mixed.report(.deduction,month:current,compare:"",query:"")
        let total=try DeskLine.reportTotal(detail,page:.deduction)
        precondition(detail.count==5 && total==totals.total)
        let incomplete=try DeskLine.reportTotal(detail+[DeskLine("","","",nil,note:"⟦حالة الاستقطاع:موقوف")],page:.deduction)
        precondition(incomplete==nil)
        let bank = try snapshot.report(.bank,month:current,compare:"",query:"")
        precondition(bank.count == 2 && bank.first?.value == 580000)
        let books = try snapshot.report(.archive,month:current,compare:"",query:"")
        let pdf = try books.first?.pdf?.read()
        precondition(pdf?.starts(with: Data("%PDF".utf8)) == true)
        let groups = try snapshot.report(.agencies,month:current,compare:"",query:"")
        precondition(groups.count == 2 && groups.compactMap(\.value).reduce(0,+) == 580000)
        let expectedReports: Set<Desk> = [
            .deduction, .bank, .transfers, .audit, .trust, .funding, .variance,
            .contracts, .command, .health, .fund, .grouped, .food, .tax, .leave, .zero, .csv
        ]
        precondition(Set(Desk.reports) == expectedReports, "Unexpected report destinations")
        precondition(Desk.reports.count == expectedReports.count, "Duplicate report destination")
        for shortcut in [Desk.agencies, .individual, .history] {
            precondition(shortcut.registerDestination == .deduction, "Legacy deduction shortcut: \(shortcut)")
        }
        for page in Desk.allCases {
            _ = try snapshot.report(page,month:current,compare:snapshot.months[1],query:"")
        }
        let empty = try snapshot.filter(month: snapshot.months[1], kind: .salary, query: "")
        precondition(empty.isEmpty)
        for name in ["damaged", "duplicate", "bad-pay", "future", "missing",
                     "duplicate-trust", "missing-trust", "wrong-trust-count",
                     "missing-approval", "wrong-approval-count"] {
            do { _ = try PayrollSnapshot.open(file(name)); fatalError("Invalid archive accepted: \(name)") }
            catch is BackupError {}
        }
        for name in ["legacy", "approved", "separate-trust", "embedded-trust", "approved-with-trust", "v17"] {
            let result = try PayrollSnapshot.open(file(name))
            precondition(result.records[.deduction]?.count == 4)
            if name == "approved" { precondition(result.extra.pages[.transfers]?[current]?.count == 2) }
            if name == "separate-trust" {
                precondition(result.extra.pages[.trust]?[current]?.first?.value == 4800)
                let names = try result.personSeeds()
                precondition(names.contains { $0.source == .trust && $0.name == "اسم أمانة تجريبي" })
                let sources = Set(names.filter { $0.name == salaries[0].name }.map(\.source))
                precondition(sources.isSuperset(of: [.salary,.deduction]))
            }
        }
        let cancelled = Task {
            while !Task.isCancelled { await Task.yield() }
            return try PayrollSnapshot.open(file("valid"))
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Cancelled read succeeded") }
        catch is CancellationError {}
        print("Payroll reader checks passed")
    }
}
