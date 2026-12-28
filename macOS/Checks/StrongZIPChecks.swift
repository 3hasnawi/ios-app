import Foundation
import ZIPFoundation

@main enum StrongZIPChecks {
    static func main() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:dir) }
        let out = dir.appendingPathComponent("test.zip")
        let data = Data(repeating:77,count:400000)
        try StrongBackupZIP.create(at:out) { zip in
            try zip.add("empty",size:0) { _ in }
            try zip.add("تجربة",size:UInt64(data.count)) { consume in
                try consume(data.prefix(10))
                try consume(data.dropFirst(10))
            }
        }
        let zip = try Archive(url:out,accessMode:.read)
        let empty = try CheckedArchive.data(zip["empty"]!,from:zip,limit:0)
        let test = try CheckedArchive.data(zip["تجربة"]!,from:zip,limit:400000)
        precondition(empty.isEmpty && data == test)
        let invalid = dir.appendingPathComponent("bad.zip")
        for count: UInt64 in [100,500000,400000] {
            do {
                try StrongBackupZIP.create(at:invalid) { writer in
                    try writer.add("file",size:count) { try $0(data) }
                    try writer.add("file",size:0) { _ in }
                }
                fatalError("accepted a wrong size or duplicate")
            } catch is CheckedArchive.Failure {}
            precondition(!fm.fileExists(atPath:invalid.path))
        }
        let cancelled = Task.detached {
            try StrongBackupZIP.create(at:invalid) { writer in
                try writer.add("file",size:400000) { consume in
                    withUnsafeCurrentTask { $0?.cancel() }
                    try consume(data)
                }
            }
        }
        do {try await cancelled.value; fatalError("ignored cancellation")} catch is CancellationError {}
        precondition(!fm.fileExists(atPath:invalid.path))
        print("PASS empty, UTF-8, chunking, size mismatch, duplicate, cancellation")
    }
}
