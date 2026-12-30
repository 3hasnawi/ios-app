from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[2]
s=(root/'SalaryApp/Shortcuts.swift').read_text()
start=s.index('@MainActor @Observable\nfinal class DatabaseHealth')
end=s.index('/// ينقل',start)
boot=s[start:end]
# Recovery itself is exercised through SwiftData in the simulator; isolate the startup coordinator here.
a=boot.index('    nonisolated private static func recoveredURL(')
cleanup=boot[boot.index('    nonisolated private static func inactiveDriveStores()'):boot.index('    /// لا تُلمس')].replace('URL.applicationSupportDirectory', 'URL(fileURLWithPath: FileManager.default.currentDirectoryPath)')
boot=boot[:a] + '    nonisolated static func driveStoreURL(_ id: UUID) -> URL { recoveredURL(id.uuidString) }\n    nonisolated static func recoveredURL(_ id: String) -> URL { URL(fileURLWithPath: "/fictional/" + id) }\n    nonisolated static func makeRecoveredContainer(_ url: URL) throws -> ModelContainer { try ModelContainer(for: Employee.self) }\n' + cleanup + '}\n'
ledger=(root/'SalaryApp/LedgerFiles.swift').read_text().split('#if os(iOS)')[0].replace('URL.applicationSupportDirectory', 'URL(fileURLWithPath: FileManager.default.currentDirectoryPath)')
production='import Foundation\nimport Observation\n'+boot+ledger
stubs='''import Foundation
final class ModelContainer: @unchecked Sendable {
    static var count = 0
    init(for models: Any.Type...) throws { precondition(!Thread.isMainThread); Self.count += 1 }
}
enum PayrollMonth {} ; enum Employee {} ; enum Deduction {} ; enum StaffMember {} ; enum ExecutionAccount {}
actor DeductionEntityEditor {
    init(modelContainer: ModelContainer) {}
    func recoverIfNeeded() throws -> Bool { false }
}
@MainActor enum EntityRenameEffects { static func refresh() async {} }
enum RestoreSafety {
    static var failed = false
    static func recoverIfNeeded() throws {
        Thread.sleep(forTimeInterval: 0.02)
        if !failed { failed = true; throw NSError(domain: "fictional-startup", code: 1) }
    }
}
'''
main='''import Foundation
@main struct Test {
    @MainActor static func main() async throws {
        do { try await SharedModel.ensureReady(); fatalError("Expected safe startup failure") } catch { }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("OneDriveDatabases")
        let old = root.appendingPathComponent(UUID().uuidString), keep = root.appendingPathComponent(UUID().uuidString)
        let new = root.appendingPathComponent(UUID().uuidString)
        for url in [old, keep] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        async let first = SharedModel.ensureReady()
        async let second = SharedModel.ensureReady()
        let (a,b) = try await (first,second)
        precondition(a === b && a === SharedModel.container && ModelContainer.count == 1)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        UserDefaults.standard.set(keep.lastPathComponent, forKey: "activeDriveDatabase")
        defer { UserDefaults.standard.removeObject(forKey: "activeDriveDatabase") }
        await SharedModel.cleanInactiveDriveStores()
        precondition(!FileManager.default.fileExists(atPath: old.path))
        precondition([new, keep].allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        SharedModel.health.restoring = true
        do { try await SharedModel.ensureReady(); fatalError("An intent read partial restore data") } catch { }
        SharedModel.health.restoring = false
        SharedModel.health.restartRequired = true
        do { try await SharedModel.ensureReady(); fatalError("Partial restore was exposed") } catch { }
        print("Startup retries, concurrent callers and recovery blocking passed")
    }
}
'''
with tempfile.TemporaryDirectory() as temp:
 p=Path(temp);(p/'Production.swift').write_text(production);(p/'Stubs.swift').write_text(stubs);(p/'Test.swift').write_text(main)
 subprocess.run(['swiftc','Production.swift','Stubs.swift','Test.swift','-o','test'],cwd=p,check=True)
 subprocess.run([str(p/'test')],cwd=p,check=True)
