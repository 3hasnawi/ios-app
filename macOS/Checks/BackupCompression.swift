import Foundation

// Pass a synthetic archive. All revisions and exports stay in an isolated directory.
@main enum BackupCompression {
    static func main() async throws {
        setbuf(stdout,nil)
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let db = PayrollStore(root:root.appendingPathComponent("Library"))
        let original = try db.install(input,name:"synthetic",expected:nil)
        let revision = original.history.current!
        let file = root.appendingPathComponent("test.zip")
        var first = ""
        for operation in ["before","after","repeat"] {
            let start = ContinuousClock.now
            if operation == "before" {
                try db.export(revision,to:file,verifyContents:true)
            } else {
                let receipt = try db.exportBackup(revision,to:file)
                let size = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize!
                precondition(receipt.bytes == size)
                if first.isEmpty { first = receipt.digest }
                precondition(first == receipt.digest)
            }
            let elapsed = start.duration(to:.now)
            let digest = try PayrollStore.digest(file)
            precondition(digest == (operation == "before" ? revision.digest : first))
            print(operation,try file.resourceValues(forKeys:[.fileSizeKey]).fileSize!,elapsed,digest)
        }
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try db.exportBackup(revision,to:file)
        }
        do { _ = try await task.value; fatalError("ignored cancellation") } catch is CancellationError {}
        let retained = try PayrollStore.digest(file)
        let current = try db.resume()!.history.current
        precondition(retained == first && current == revision)
        let restored = PayrollStore(root:root.appendingPathComponent("restored"))
        let imported = try restored.install(file,name:"verified",expected:nil)
        precondition(imported.snapshot.months == original.snapshot.months)
        let internalCopy = root.appendingPathComponent("local.zip")
        try db.export(revision,to:internalCopy)
        let localHash = try PayrollStore.digest(internalCopy)
        precondition(localHash == revision.digest)
        print("PASS cancellation, deterministic ZIP, restore and unchanged local archive")
    }
}
