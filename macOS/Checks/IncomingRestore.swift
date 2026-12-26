import Foundation

// Pass two distinct, valid synthetic archives. This never opens the user's store.
@main enum IncomingRestore {
    // The newly installed session must query SQLite without holding a second copy.
    static func compareIndex(_ indexed:PayrollSnapshot,with archive:URL)throws {
        precondition(indexed.records.isEmpty && indexed.extra.pages.isEmpty && indexed.extra.personLookups.isEmpty)
        let raw=try PayrollSnapshot.open(archive)
        let sample=try PayrollSnapshot.scan(archive,rowLimit:2,flush:{$0.pages.removeAll()})
        let lookups=try indexed.fetchPersonLookups?()
        precondition(lookups==raw.extra.personLookups && indexed.extra.agencyCounts==raw.extra.agencyCounts)
        for (kind,months) in raw.records {
            for (month,rows) in months {
                let loaded=try indexed.filter(month:month,kind:kind,query:"")
                let expected=kind == .salary ? MonthStats(rows):MonthStats.deductions(rows)
                precondition(loaded.map(\.id)==rows.map(\.id))
                precondition(sample.records[kind]?[month]?.map(\.id)==rows.prefix(2).map(\.id))
                for snapshot in [indexed,sample] {
                    let stats=snapshot.stats[kind]![month]!
                    precondition(stats.storedCount==rows.count && stats.total==expected.total &&
                                 stats.count==expected.count && stats.missing==expected.missing)
                }
            }
        }
        for (page,months) in raw.extra.pages {
            for (month,rows) in months {
                let lines=try indexed.lines(page,month:month)
                precondition(lines.map(\.first)==rows.map(\.first) && lines.map(\.value)==rows.map(\.value))
            }
        }
        print("PASS indexed rows, preview limits, totals, reports and lookups")
    }

    static func main() async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let db=PayrollStore(root:root)
        let a=URL(fileURLWithPath:CommandLine.arguments[1])
        let b=URL(fileURLWithPath:CommandLine.arguments[2])
        let digest=try PayrollStore.digest(b)
        let installed=try db.install(a,name:"original",expected:nil)
        let original=installed.history.current!
        try compareIndex(installed.snapshot,with:a)
        precondition(digest != original.digest)
        try PayrollStore.verifyForUpload(b,digest:digest)
        do {
            try PayrollStore.verifyForUpload(b,digest:original.digest)
            fatalError("accepted a changed upload")
        } catch is StoreProblem {}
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
        try FileManager.default.removeItem(at: root.appendingPathComponent("current.json"))
        let recovered = try db.resume()
        precondition(recovered?.history.current == current)
        let database = root.appendingPathComponent(current.id.uuidString).appendingPathComponent("records.sqlite")
        try Data("broken test index".utf8).write(to: database)
        let rebuilt = try db.resume()
        precondition(rebuilt?.history.current?.digest == digest && rebuilt?.rebuilt == true)
        let output = root.appendingPathExtension("zip")
        defer { try? FileManager.default.removeItem(at: output) }
        try db.export(rebuilt!.history.current!, to: output)
        try Data("damaged test archive".utf8).write(to: db.archive(current.id))
        do { try db.export(rebuilt!.history.current!, to: output); fatalError("replaced good ZIP") }
        catch is StoreProblem {}
        let retained = try PayrollStore.digest(output)
        precondition(retained == digest)
        print("PASS pointer recovery, index rebuild and export protection")
        if CommandLine.arguments.count > 3 {
            let bank = URL(fileURLWithPath:CommandLine.arguments[3])
            try PayrollStore.verifyForUpload(bank,digest:PayrollStore.digest(bank))
            let snapshot = try PayrollSnapshot.open(bank)
            let credits = try snapshot.lines(.bank,month:"تشرين الثاني 2026")
            precondition(credits.count == 1)
            print("PASS iPhone bank-only ZIP on Mac")
        }
        for file in CommandLine.arguments.dropFirst(4) {
            let invalid = URL(fileURLWithPath:file)
            do {
                try PayrollStore.verifyForUpload(invalid,digest:PayrollStore.digest(invalid))
                fatalError("published corrupt ledger")
            } catch { print("PASS rejected",invalid.lastPathComponent) }
        }
        print("PASS staging while open, hash mismatch, lazy queries, stale restore, duplicate, cancellation, single revision and reopen")
    }
}
