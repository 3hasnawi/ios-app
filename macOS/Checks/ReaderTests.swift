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
        let bank = try snapshot.report(.bank,month:current,compare:"",query:"")
        precondition(bank.count == 2 && bank.first?.value == 580000)
        let books = try snapshot.report(.archive,month:current,compare:"",query:"")
        let pdf = try books.first?.pdf?.read()
        precondition(pdf?.starts(with: Data("%PDF".utf8)) == true)
        let groups = try snapshot.report(.agencies,month:current,compare:"",query:"")
        precondition(groups.count == 2 && groups.compactMap(\.value).reduce(0,+) == 580000)
        precondition(Desk.reports.count == 19 && Set(Desk.reports).count == 19)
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
            if name == "separate-trust" { precondition(result.extra.pages[.trust]?[current]?.first?.value == 4800) }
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
