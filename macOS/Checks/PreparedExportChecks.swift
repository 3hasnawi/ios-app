import Foundation
import Darwin

// swiftc Sources/PreparedExport.swift Checks/PreparedExportChecks.swift -o /tmp/check-prepared
@main enum PreparedExportChecks {
    enum Failure: Error { case stale }
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root, withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        let old = Data("old".utf8), external = Data("external".utf8)
        for ext in ["csv","zip","pdf"] {
            let url = root.appendingPathComponent("تجربة."+ext)
            let file = CommandLine.arguments.dropFirst().first { $0.hasSuffix("."+ext) }
            let data = try file.map { try Data(contentsOf:URL(fileURLWithPath:$0)) } ?? Data(ext.utf8)
            var count = 0
            for existing in [false,true] {
                if existing { try old.write(to:url) }
                let cancelled = Task.detached {
                    withUnsafeCurrentTask { $0?.cancel() }
                    try PreparedExport.save(data,to:url) { fatalError("registered after cancellation") }
                }
                do { try await cancelled.value; fatalError() } catch is CancellationError {}
                precondition((try? Data(contentsOf:url)) == (existing ? old : nil))
                do {
                    try PreparedExport.save(data,to:url) { () throws -> Void in
                        precondition((try? Data(contentsOf:url)) == data)
                        throw Failure.stale
                    }
                    fatalError()
                } catch Failure.stale {}
                precondition((try? Data(contentsOf:url)) == (existing ? old : nil))
                if existing {
                    let fd = open(url.path,O_RDWR | O_EXLOCK | O_NONBLOCK)
                    precondition(fd >= 0)
                    do { try PreparedExport.save(data,to:url){fatalError("locked")} }
                    catch is PreparedExport.Failure {}
                    close(fd)
                    precondition((try? Data(contentsOf:url)) == old)
                }
                try PreparedExport.save(data,to:url) {
                    precondition((try? Data(contentsOf:url)) == data)
                    count += 1
                }
                try fm.removeItem(at:url)
            }
            precondition(count == 2)
            do {try PreparedExport.save(data,to:url.appendingPathComponent("bad")){fatalError()}} catch {}
            for replace in [true,false] {
                try old.write(to:url)
                do {
                    try PreparedExport.save(data,to:url) { () throws -> Void in
                        try external.write(to:url,options:replace ? .atomic : [])
                        throw Failure.stale
                    }
                    fatalError()
                } catch let error as PreparedExport.Failure {
                    let path = error.localizedDescription.components(separatedBy:" الملف المحفوظ للمراجعة في ").last!
                    let recovered = URL(fileURLWithPath:path)
                    precondition((try? Data(contentsOf:recovered)) == old)
                    precondition((try? Data(contentsOf:url)) == external)
                    try fm.removeItem(at:recovered)
                    _ = rmdir(recovered.deletingLastPathComponent().path)
                }
            }
            print("PASS",ext,data.count,"bytes, cancel, locked, rollback, success, write error, external replacement/edit")
        }
    }
}
