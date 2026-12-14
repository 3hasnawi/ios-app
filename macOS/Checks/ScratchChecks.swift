import Foundation
import Darwin

// swiftc Sources/ScratchSpace.swift Checks/ScratchChecks.swift -o /tmp/ScratchChecks
@main enum ScratchChecks {
    static let fm = FileManager.default
    static let sample = Data("test-data".utf8)
    static let other = Data("different".utf8)
    static let stage = "scratch/0123456789abcdef0123456789abcdef/"
    static let archive = stage + "نسخة الرواتب.zip"
    static func exists(_ file: URL) -> Bool { fm.fileExists(atPath: file.path) }

    static func main() throws {
        if CommandLine.arguments.count == 3 {
            let parent = URL(fileURLWithPath: CommandLine.arguments[1])
            let job = try ScratchSpace(CommandLine.arguments[2] == "print" ? .printPDF : .ledger, parent: parent)
            let name = CommandLine.arguments[2] == "print" ? "statement.pdf" : "base.zip"
            try sample.write(to: job.root.appendingPathComponent(name))
            withExtendedLifetime(job) { _exit(7) } // no deinit
        }
        let parent = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: parent) }
        let original = parent.appendingPathComponent("original.zip")
        try sample.write(to: original)
        @Sendable func sweep() { ScratchSpace.recover(in: parent) { _ in original } }
        func abandoned(_ kind: String = "ledger") throws -> URL {
            let before = try Set(fm.contentsOfDirectory(atPath: parent.path))
            let child = Process()
            child.executableURL = Bundle.main.executableURL!
            child.arguments = [parent.path, kind]
            try child.run()
            child.waitUntilExit()
            precondition(child.terminationStatus == 7)
            let diff = try Set(fm.contentsOfDirectory(atPath: parent.path)).subtracting(before)
            precondition(diff.count == 1)
            return parent.appendingPathComponent(diff.first!)
        }
        func create(_ root: URL, _ name: String, bytes: Data = sample) throws {
            let path = root.appendingPathComponent(name)
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: path)
        }
        func normal() throws -> URL {
            let space = try ScratchSpace(.ledger, parent: parent)
            try create(space.root, "base.zip")
            try create(space.root, stage + "lookup.db")
            withExtendedLifetime(space) {
                sweep()
                precondition(exists(space.root.appendingPathComponent("base.zip")))
            }
            return space.root
        }
        let ended = try normal()
        precondition(!exists(ended))
        enum Failure: Error { case simulated }
        var failed: URL?
        do {
            let space = try ScratchSpace(.printPDF, parent: parent)
            failed = space.root
            try create(space.root, "statement.pdf")
            throw Failure.simulated
        } catch Failure.simulated {}
        precondition(!exists(failed!))
        let stale = try abandoned()
        try create(stale, "scratch/current")
        try create(stale, "scratch/import.lock")
        try create(stale, "scratch/device-preferences.json")
        try create(stale, archive)
        try create(stale, stage + "lookup.db")
        let pdf = try abandoned("print")
        precondition(exists(pdf.appendingPathComponent("statement.pdf")))
        let held = open(stale.appendingPathComponent(".owner-v1").path, O_RDONLY | O_SHLOCK)
        precondition(held >= 0)
        sweep()
        precondition(exists(stale) && !exists(pdf))
        close(held)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in sweep() }
        precondition(!exists(stale))
        print("PASS normal, failure, interrupted print, live leases and concurrent recovery")

        let unique = try abandoned()
        try create(unique, archive, bytes: other)
        try create(unique, "backup.zip", bytes: other)
        try create(unique, "scratch/unknown/lookup.db")
        try create(unique, "extra.dat")
        try create(unique, stage + "lookup.db-wal")
        try create(unique, stage + "lookup.db")
        let link = try abandoned()
        try fm.createSymbolicLink(at: link.appendingPathComponent("scratch"), withDestinationURL: unique.appendingPathComponent("scratch"))
        try fm.removeItem(at: link.appendingPathComponent("base.zip"))
        try fm.createSymbolicLink(at: link.appendingPathComponent("base.zip"), withDestinationURL: original)
        let missing = try abandoned()
        precondition(exists(missing.appendingPathComponent("base.zip")))
        ScratchSpace.recover(in: parent) { _ in nil }
        precondition(exists(missing.appendingPathComponent("base.zip")))
        let bad = try abandoned()
        try create(bad, ".owner-v1", bytes: other)
        let renamed = try abandoned()
        let wrong = parent.appendingPathComponent("Mahasibi-work-v1-" + UUID().uuidString)
        try fm.moveItem(at: renamed, to: wrong)
        let unmarked = parent.appendingPathComponent("Mahasibi-work-v1-" + UUID().uuidString)
        try create(unmarked, "base.zip")
        let legacy = parent.appendingPathComponent("Mahasibi-" + UUID().uuidString)
        try create(legacy, stage + "lookup.db")
        try create(legacy, "backup.zip")
        let transfer = parent.appendingPathComponent("Mahasibi-restore-" + UUID().uuidString)
        try create(transfer, "backup.zip")
        sweep()
        for file in [original, wrong.appendingPathComponent("base.zip"), unmarked.appendingPathComponent("base.zip"),
                     unique.appendingPathComponent("extra.dat"),unique.appendingPathComponent("scratch/unknown/lookup.db"),
                     bad.appendingPathComponent("base.zip"), legacy.appendingPathComponent(stage + "lookup.db"),
                     legacy.appendingPathComponent("backup.zip"), transfer.appendingPathComponent("backup.zip")] {
            let bytes = try Data(contentsOf: file)
            precondition(bytes == sample)
        }
        for file in [archive,"backup.zip"] {
            let bytes = try Data(contentsOf: unique.appendingPathComponent(file))
            precondition(bytes == other)
        }
        precondition(!exists(unique.appendingPathComponent(stage + "lookup.db")))
        precondition(!exists(unique.appendingPathComponent(stage + "lookup.db-wal")))
        precondition(exists(link.appendingPathComponent("base.zip")))
        print("PASS different archives, missing original, links, unknown files, invalid marker, legacy and restore")
    }
}
