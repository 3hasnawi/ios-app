from pathlib import Path
import subprocess,tempfile,uuid
root=Path(__file__).resolve().parents[2]
s=(root/'SalaryApp/RestoreSafety.swift').read_text().replace('nonisolated ','')
a=s.index('    static var root: URL');b=s.index('    static var pending:',a)
s=s[:a]+'    static var root: URL { testRoot.appendingPathComponent("journal") }\n'+s[b:]
with tempfile.TemporaryDirectory() as temp:
 p=Path(temp);(p/'Recovery.swift').write_text(s)
 (p/'main.swift').write_text('''import Foundation
import SQLite3
let args = CommandLine.arguments
let testRoot = args.count > 1 ? URL(fileURLWithPath: args[1]) : FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: testRoot, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: testRoot) }
enum RefundStorage { static let local = RefundStorageRoot(); struct RefundStorageRoot { var root: URL { testRoot.appendingPathComponent("refunds") } } }
enum RefundBackup { static let lock = NSLock() }
enum OfficialBookFiles { static var root: URL { testRoot.appendingPathComponent("books") } }
if args.count > 1 {
    let suite = args[2], phase = args[3]
    let prefs = UserDefaults(suiteName: suite)!
    let keys = ["activeDriveDatabase", "salaryTrustLedgerV1", "monthlyTransferApprovalsV1", "executionAccountsData"]
    if phase == "reopen" {
        try RestoreSafety.recoverIfNeeded(defaults: prefs, domain: suite)
        try RestoreSafety.recoverIfNeeded(defaults: prefs, domain: suite)
        precondition(!RestoreSafety.pending && prefs.string(forKey: keys[0]) == "old")
        precondition(prefs.data(forKey: keys[1]) == Data([1]) && prefs.data(forKey: keys[2]) == Data([2]))
        precondition(prefs.object(forKey: keys[3]) == nil && prefs.string(forKey: "unrelated") == "retained")
        prefs.removePersistentDomain(forName: suite)
        exit(0)
    }
    prefs.setPersistentDomain([keys[0]: "old", keys[1]: Data([1]), keys[2]: Data([2])], forName: suite)
    precondition(prefs.synchronize())
    try RestoreSafety.prepareImport(keys: keys, defaults: prefs, domain: suite)
    prefs.set("retained", forKey: "unrelated")
    let changes: [Any] = ["new", Data([10]), Data([20]), Data([30])]
    for index in 0..<Int(phase)! { prefs.set(changes[index], forKey: keys[index]) }
    precondition(prefs.synchronize())
    _exit(77)
}
let store=testRoot.appendingPathComponent("test.sqlite")
var db: OpaquePointer?
precondition(sqlite3_open(store.path,&db) == SQLITE_OK)
precondition(sqlite3_exec(db,"PRAGMA journal_mode=WAL; CREATE TABLE sample(value TEXT); INSERT INTO sample VALUES ('original');",nil,nil,nil) == SQLITE_OK)
try FileManager.default.createDirectory(at: OfficialBookFiles.root,withIntermediateDirectories: true)
let book=OfficialBookFiles.root.appendingPathComponent("fictional.txt")
try Data("original book".utf8).write(to:book)
fputs("prepare checkpoint\\n", stderr)
let domain="fictional-recovery-"+UUID().uuidString
let defaults=UserDefaults(suiteName:domain)!
defer { defaults.removePersistentDomain(forName:domain) }
defaults.set("original settings",forKey:"fixture")
try FileManager.default.createDirectory(at: RefundStorage.local.root, withIntermediateDirectories: true)
let refund = RefundStorage.local.root.appendingPathComponent("draft.json")
try Data("original refund".utf8).write(to:refund)
try RestoreSafety.prepare(store:store,includeRefunds:true,defaults:defaults,domain:domain)
precondition(RestoreSafety.pending)
precondition(sqlite3_exec(db,"UPDATE sample SET value='partial';",nil,nil,nil) == SQLITE_OK)
try Data("partial book".utf8).write(to:book)
try Data("partial refund".utf8).write(to:refund)
defaults.set("partial settings",forKey:"fixture")
sqlite3_close(db)
fputs("recover checkpoint\\n", stderr)
try RestoreSafety.recoverIfNeeded(defaults:defaults,domain:domain)
precondition(!RestoreSafety.pending)
let restoredRefund = try Data(contentsOf:refund)
precondition(restoredRefund == Data("original refund".utf8))
precondition(defaults.string(forKey:"fixture") == "original settings")
precondition(try String(contentsOf:book,encoding:.utf8) == "original book")
precondition(sqlite3_open(store.path,&db) == SQLITE_OK)
var stmt: OpaquePointer?
precondition(sqlite3_prepare_v2(db,"SELECT value FROM sample",-1,&stmt,nil) == SQLITE_OK)
precondition(sqlite3_step(stmt) == SQLITE_ROW)
precondition(String(cString:sqlite3_column_text(stmt,0)) == "original")
sqlite3_finalize(stmt);sqlite3_close(db)
try RestoreSafety.recoverIfNeeded(defaults:defaults,domain:domain)
try RestoreSafety.prepareSwitch(store:store,includeRefunds:true,defaults:defaults,domain:domain)
precondition(!FileManager.default.fileExists(atPath: book.path))
try FileManager.default.createDirectory(at: OfficialBookFiles.root, withIntermediateDirectories:true)
try Data("replacement book".utf8).write(to:book)
defaults.set("new candidate",forKey:"activeDriveDatabase")
try RestoreSafety.recoverIfNeeded(defaults:defaults,domain:domain)
let previousBook = try Data(contentsOf:book), previousRefund = try Data(contentsOf:refund)
precondition(previousBook == Data("original book".utf8) && previousRefund == restoredRefund)
precondition(defaults.string(forKey:"activeDriveDatabase") == nil && !RestoreSafety.pending)
print("Interrupted in-place restore and staged database switch both rolled back")
'''.replace('precondition(try String(contentsOf:book,encoding:.utf8) == "original book")','let restoredBook = try String(contentsOf:book,encoding:.utf8)\nprecondition(restoredBook == "original book")'))
 subprocess.run(['swiftc','Recovery.swift','main.swift','-o','test'],cwd=p,check=True)
 subprocess.run([str(p/'test')],cwd=p,check=True)
 for phase in range(5):
  args=[str(p/'test'),str(p/'interrupted'),"test-atomic-"+uuid.uuid4().hex]
  assert subprocess.run(args+[str(phase)],cwd=p).returncode == 77
  subprocess.run(args+['reopen'],cwd=p,check=True)
 print('PASS forced process exit before, during and after settings update, followed by two recoveries at each point')
