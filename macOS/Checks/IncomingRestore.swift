import Foundation

// Pass two distinct, valid synthetic archives. This never opens the user's store.
@main enum IncomingRestore {
    static func main() async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let db=PayrollStore(root:root)
        let a=URL(fileURLWithPath:CommandLine.arguments[1])
        let b=URL(fileURLWithPath:CommandLine.arguments[2])
        let digest=try PayrollStore.digest(b)
        let original=try db.install(a,name:"original",expected:nil).history.current!
        precondition(digest != original.digest)
        let staging=Task.detached{try PayrollStore.Incoming(file:b,name:"test",digest:digest)}
        let existing=try db.resume()
        precondition(existing?.history.current==original)
        let incoming=try await staging.value
        do{
            _=try PayrollStore.Incoming(file:b,name:"bad",digest:original.digest)
            fatalError("accepted an incorrect digest")
        }catch is StoreProblem{}
        let stale=try PayrollStore.Incoming(file:a,name:"stale",digest:original.digest)
        let accepted=try db.accept(incoming,expected:original.id)
        let current=accepted.history.current!
        precondition(current.digest==digest)
        let month=accepted.snapshot.months[0]
        let rows=try accepted.snapshot.filter(month:month,kind:.salary,query:"")
        precondition(!rows.isEmpty)
        do{
            _=try db.accept(stale,expected:original.id)
            fatalError("overwrote newer data")
        }catch is StoreProblem{}
        let same=try PayrollStore.Incoming(file:b,name:"repeat",digest:digest)
        let again=try db.accept(same,expected:current.id)
        precondition(again.history.current==current)
        let cancelled=Task.detached{
            withUnsafeCurrentTask{$0?.cancel()}
            return try db.accept(stale,expected:current.id)
        }
        do{_=try await cancelled.value;fatalError("ignored cancellation")}catch is CancellationError{}
        let reopened=try db.resume()
        precondition(reopened?.history.current==current)
        let files=try FileManager.default.contentsOfDirectory(atPath:root.path).filter{UUID(uuidString:$0) != nil}
        precondition(files==[current.id.uuidString])
        print("PASS staging while open, hash mismatch, lazy queries, stale restore, duplicate, cancellation, single revision and reopen")
    }
}
