import Foundation
@testable import MahasibiMac

// Inputs are two fictional backups of the same ledger, before and after cancelling a payment.
@main enum TrustRestoreTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PayrollStore(root: root)
        let paid = URL(fileURLWithPath: CommandLine.arguments[1])
        let cancelled = URL(fileURLWithPath: CommandLine.arguments[2])
        let initial = try store.install(cancelled, name: "fixture", expected: nil).history.current!
        let incoming = try PayrollStore.Incoming(file: paid, name: "older")
        let loss = try store.reviewTrust(incoming, current: initial)
        precondition(loss.cancellations.count == 1 && loss.payments.isEmpty)
        let untouched = try store.history().current
        precondition(untouched == initial)
        do {
            _ = try store.accept(incoming, expected: initial.id, reviewedDigest: "stale")
            fatalError("stale approval")
        } catch is StoreProblem {}
        let copy = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".zip")
        defer { try? FileManager.default.removeItem(at:copy) }
        _ = try store.exportBackup(initial,to:copy,requireNew:true)
        let duplicate = try PayrollStore.Incoming(file:copy,name:"safety")
        let compared = try store.reviewTrust(duplicate,current:initial)
        precondition(!compared.needsDecision)
        do {
            _ = try store.exportBackup(initial,to:copy,requireNew:true)
            fatalError("overwrote safety backup")
        } catch is StoreProblem {}
        let unchanged = try store.history().current
        precondition(unchanged==initial)
        print("PASS verified safety ZIP, identical on reopen, failed overwrite preserved current store")
        let saved = try store.accept(incoming, expected: initial.id, reviewedDigest: initial.digest).history.current!
        let same = try PayrollStore.Incoming(file: paid, name: "same")
        let identical = try store.reviewTrust(same, current: saved)
        precondition(!identical.needsDecision)
        let reversed = try PayrollStore.Incoming(file: cancelled, name: "newer", digest: initial.digest)
        let changed = try store.reviewTrust(reversed, current: saved)
        precondition(changed.payments.count == 1 && changed.cancellations.isEmpty)
        let final = try store.history().current
        precondition(final == saved)
        if CommandLine.arguments.count == 5 {
            let newer=try PayrollStore.Incoming(file:URL(fileURLWithPath:CommandLine.arguments[3]),name:"newer")
            let before=try store.accept(newer,expected:saved.id,reviewedDigest:saved.digest).history.current!
            let older=try PayrollStore.Incoming(file:URL(fileURLWithPath:CommandLine.arguments[4]),name:"older")
            let report=try store.reviewTrust(older,current:before)
            print(report.summary)
            for name in ["أشهر الرواتب","أشهر الاستقطاعات","حسابات الجهات","التحويلات المعتمدة","قوالب الكتب"] {
                precondition(report.sections.contains { $0.title==name },name)
            }
            let after=try store.history().current
            precondition(after==before)
            print("PASS Mac comparison on synthetic approved and earlier archives")
        }
        print("PASS Mac staging, declined restore, stale decision, explicit restore, identical backup and reversed payment")
    }
}
