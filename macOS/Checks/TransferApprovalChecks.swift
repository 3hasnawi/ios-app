// Compile with the Mac app sources and embedded MacLedger. Pass a synthetic
// unapproved ZIP and the month. All mutations use a disposable local store.
import Foundation

@main enum TransferApprovalChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = PayrollStore(root: root)
        let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
        let month = CommandLine.arguments[2]
        var revision = try db.install(fixture, name: "Test", expected: nil).history.current!
        func run(_ cmd: FinanceCommand) throws -> FinancePage {
            let start = Date()
            let result = try FinanceCall(revision: revision, month: month, page: "transfers", command: cmd).run(store: db)
            if let saved = result.session?.history.current { revision = saved }
            print(cmd.op, Date().timeIntervalSince(start))
            return result.page
        }
        func action(_ page: FinancePage, _ op: String) throws -> FinanceCommand {
            guard let cmd = page.actions.first(where: { $0.op == op }) else { throw StoreProblem(op) }
            return cmd
        }
        for _ in 0..<2 {
            let initial = revision.id
            let live = try run(.init("transfers"))
            let review = try run(action(live, "review"))
            precondition(revision.id == initial)
            _ = try run(action(review, "approve"))
            precondition(revision.id != initial)
            let approved = revision.id
            let saved = try run(.init("transfers"))
            try verify(db, revision)
            _ = try run(action(saved, "cancelApproval"))
            precondition(revision.id != approved)
            try verify(db, revision)
        }
        _ = try action(run(.init("transfers")), "review")
    }

    static func verify(_ db: PayrollStore, _ revision: LocalRevision) throws {
        let resumed = try db.resume()!.snapshot
        let rebuilt = try PayrollSnapshot.open(db.archive(revision.id))
        precondition(resumed.months == rebuilt.months)
        for page in [Desk.transfers, .deferred, .grouped, .contracts, .bank, .tax, .salary, .deduction] {
            for month in rebuilt.months {
                let expected = try rebuilt.report(page, month: month, compare: "", query: "")
                let actual = try resumed.report(page, month: month, compare: "", query: "")
                precondition(expected.elementsEqual(actual) { a, b in
                    a.first == b.first && a.second == b.second && a.third == b.third &&
                    a.last == b.last && a.note == b.note && a.value == b.value
                }, "Mismatch: \(page) \(month)")
            }
        }
        print("PASS reopen")
    }
}
