import Foundation
import SQLite3
import CryptoKit
import ZIPFoundation
import Darwin

struct StoreProblem: LocalizedError {
    let errorDescription: String?
    init(_ message:String) { errorDescription = message }
    static let damaged = StoreProblem("تعذّر التحقق من البيانات المحلية. يمكنك الرجوع إلى النسخة السابقة أو استيراد نسخة سليمة.")
    static let database = StoreProblem("تعذّر إكمال عملية قاعدة البيانات. تحقق من مساحة التخزين وصلاحيات المجلد.")
    static let busy = StoreProblem("قاعدة البيانات قيد الاستخدام. حاول مجدداً بعد انتهاء العملية.")
}

private final class SQL {
    let db: OpaquePointer
    init(_ file:URL, create:Bool) throws {
        var connection: OpaquePointer?
        let flags = create ? SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(file.path,&connection,flags,nil) == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw StoreProblem.database
        }
        db = connection
    }
    deinit { sqlite3_close(db) }
    func run(_ sql:String) throws {
        guard sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK else { throw StoreProblem.database }
    }
    func statement(_ sql:String) throws -> Statement { try Statement(db,sql) }
    func read(_ sql:String,bind:((Statement)throws->Void)?=nil,_ visit:(Statement)throws->Void) throws {
        let stmt = try statement(sql)
        try bind?(stmt)
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(stmt.handle) {
            case SQLITE_ROW: try visit(stmt)
            case SQLITE_DONE: return
            default: throw StoreProblem.database
            }
        }
    }
}

private final class Statement {
    let handle: OpaquePointer
    private let transient = unsafeBitCast(-1,to:sqlite3_destructor_type.self)
    init(_ db:OpaquePointer,_ sql:String) throws {
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK, let stmt else { throw StoreProblem.database }
        handle = stmt
    }
    deinit { sqlite3_finalize(handle) }
    func put(_ i:Int32,_ text:String) throws {
        let rc = text.withCString { sqlite3_bind_text(handle,i,$0,Int32(text.utf8.count),transient) }
        guard rc == SQLITE_OK else { throw StoreProblem.database }
    }
    func put(_ i:Int32,_ data:Data) throws {
        let rc = data.withUnsafeBytes { sqlite3_bind_blob64(handle,i,$0.baseAddress,UInt64(data.count),transient) }
        guard rc == SQLITE_OK else { throw StoreProblem.database }
    }
    func finish() throws {
        guard sqlite3_step(handle) == SQLITE_DONE, sqlite3_reset(handle) == SQLITE_OK else { throw StoreProblem.database }
    }
    func text(_ i:Int32) throws -> String {
        guard let ptr = sqlite3_column_text(handle,i) else { throw StoreProblem.damaged }
        return String(decoding:UnsafeBufferPointer(start:ptr,count:Int(sqlite3_column_bytes(handle,i))),as:UTF8.self)
    }
    func data(_ i:Int32) throws -> Data {
        guard let ptr = sqlite3_column_blob(handle,i) else { throw StoreProblem.damaged }
        return Data(bytes:ptr,count:Int(sqlite3_column_bytes(handle,i)))
    }
}

// نسخة الأرشيف هي مرجع التبادل. يمكن إعادة بناء جداول العرض منها عند تلف الفهرس.
enum PayrollDatabase {
    private struct Header: Codable {
        let digest:String
        let months:[String]
        let warnings:Set<String>
        let rows:Int
        let lines:Int
        var stats:[PayrollSnapshot.Kind:[String:MonthStats]]?
        var agencies:[String:Int]?
    }
    static func write(_ snapshot:PayrollSnapshot,to url:URL,digest:String) throws {
        let sql = try SQL(url,create:true)
        try sql.run("""
            PRAGMA trusted_schema=OFF;
            PRAGMA synchronous=FULL;
            PRAGMA journal_mode=DELETE;
            BEGIN IMMEDIATE;
            PRAGMA user_version=3;
            CREATE TABLE metadata(payload BLOB NOT NULL);
            CREATE TABLE records(id INTEGER PRIMARY KEY, kind INTEGER NOT NULL, month TEXT NOT NULL,
                name TEXT NOT NULL, rank TEXT NOT NULL, place TEXT NOT NULL, note TEXT NOT NULL, amount REAL, search TEXT NOT NULL);
            CREATE TABLE reports(page TEXT NOT NULL, month TEXT NOT NULL, payload BLOB NOT NULL);
            """)
        do {
            let insert = try sql.statement("INSERT INTO records VALUES(?,?,?,?,?,?,?,?,?)")
            var count = 0, lines = 0
            for kind in PayrollSnapshot.Kind.allCases {
                for (month,rows) in snapshot.records[kind] ?? [:] {
                    for row in rows {
                        try Task.checkCancellation()
                        let stmt = insert.handle
                        guard sqlite3_bind_int64(stmt,1,Int64(row.id)) == SQLITE_OK,
                              sqlite3_bind_int(stmt,2,kind == .salary ? 0 : 1) == SQLITE_OK else { throw StoreProblem.database }
                        try insert.put(3,month)
                        try insert.put(4,row.name)
                        try insert.put(5,row.rank)
                        try insert.put(6,row.place)
                        try insert.put(7,row.note)
                        let rc = row.amount.map { sqlite3_bind_double(stmt,8,$0) } ?? sqlite3_bind_null(stmt,8)
                        guard rc == SQLITE_OK else { throw StoreProblem.database }
                        try insert.put(9,row.search)
                        try insert.finish()
                        count += 1
                    }
                }
            }
            let encoder = JSONEncoder()
            let report = try sql.statement("INSERT INTO reports VALUES(?,?,?)")
            for (page,months) in snapshot.extra.pages {
                for (month,entries) in months {
                    for entry in entries {
                        try Task.checkCancellation()
                        try report.put(1,page.rawValue)
                        try report.put(2,month)
                        try report.put(3,encoder.encode(entry))
                        try report.finish()
                        lines += 1
                    }
                }
            }
            let header = Header(digest:digest,months:snapshot.months,warnings:snapshot.extra.warnings,rows:count,lines:lines,stats:snapshot.stats,agencies:snapshot.extra.agencyCounts)
            let meta = try sql.statement("INSERT INTO metadata VALUES(?)")
            try meta.put(1,encoder.encode(header))
            try meta.finish()
            try sql.run("CREATE INDEX month_index ON records(kind,month,id); CREATE INDEX report_index ON reports(page,month);")
            try Task.checkCancellation()
            try sql.run("COMMIT")
        } catch {
            try? sql.run("ROLLBACK")
            throw error
        }
        try sql.read("PRAGMA quick_check") { guard try $0.text(0) == "ok" else { throw StoreProblem.damaged } }
    }

    private static func metadata(_ sql:SQL,digest:String)throws->Header {
        var header:Header?
        try sql.read("SELECT payload FROM metadata") {header=try JSONDecoder().decode(Header.self,from:$0.data(0))}
        guard let header,header.digest==digest else{throw StoreProblem.damaged}
        return header
    }
    static func version(_ url:URL)throws->Int32 {
        let sql=try SQL(url,create:false)
        var v:Int32=0
        try sql.read("PRAGMA user_version"){v=sqlite3_column_int($0.handle,0)}
        return v
    }

    // This database is a disposable copy until the new digest is published.
    static func upgrade(_ url:URL,from version:Int32,archive:URL,digest:String)throws {
        let sql=try SQL(url,create:true)
        try sql.run("PRAGMA trusted_schema=OFF; PRAGMA synchronous=FULL; BEGIN IMMEDIATE")
        do {
            var header=try metadata(sql,digest:digest)
            if version==1 {
                var old=0
                try sql.read("SELECT COUNT(*) FROM reports WHERE page='transfers'") {old=Int(sqlite3_column_int64($0.handle,0))}
                if old>0 {
                    let transfers=try MacLibrary.transferIndex(archive)
                    guard transfers.values.reduce(0,{$0+$1.count})==old else{throw StoreProblem.damaged}
                    try sql.run("DELETE FROM reports WHERE page='transfers'")
                    let insert=try sql.statement("INSERT INTO reports VALUES('transfers',?,?)")
                    let encoder=JSONEncoder()
                    for (month,lines) in transfers {
                        for line in lines {
                            try Task.checkCancellation()
                            try insert.put(1,month)
                            try insert.put(2,encoder.encode(line))
                            try insert.finish()
                        }
                    }
                }
            }
            // One streaming pass over the existing index. Do not decode salary
            // workbooks, PDF reports or employee details for home-screen totals.
            if header.stats==nil || header.agencies==nil {
                var stats=[PayrollSnapshot.Kind:[String:MonthStats]]()
                var agencies=[String:Int](),places=Set<String>(),count=0
                var lastMonth="",lastKind:PayrollSnapshot.Kind = .salary
                var n=0,missing=0,total=Decimal.zero
                func flush(){
                    guard n>0 else{return}
                    stats[lastKind,default:[:]][lastMonth]=MonthStats(count:n,missing:missing,total:total)
                    if lastKind == .deduction {agencies[lastMonth]=places.count}
                    places.removeAll(keepingCapacity:true)
                    n=0;missing=0;total=0
                }
                try sql.read("SELECT kind,month,amount,place FROM records ORDER BY kind,month,id"){row in
                    let kind:PayrollSnapshot.Kind=sqlite3_column_int(row.handle,0)==0 ? .salary:.deduction
                    let month=try row.text(1)
                    if kind != lastKind || month != lastMonth {flush();lastKind=kind;lastMonth=month}
                    n+=1;count+=1
                    if sqlite3_column_type(row.handle,2)==SQLITE_NULL {missing+=1}
                    else {total+=Decimal(sqlite3_column_double(row.handle,2))}
                    if kind == .deduction {places.insert(try row.text(3))}
                }
                flush()
                guard count==header.rows else{throw StoreProblem.damaged}
                header.stats=stats;header.agencies=agencies
                let update=try sql.statement("UPDATE metadata SET payload=?")
                try update.put(1,JSONEncoder().encode(header))
                try update.finish()
            }
            try Task.checkCancellation()
            try sql.run("PRAGMA user_version=3; COMMIT")
        }catch{try? sql.run("ROLLBACK");throw error}
    }

    static func read(_ url:URL,archive:URL,digest:String) throws -> PayrollSnapshot {
        let sql=try SQL(url,create:false)
        let header=try metadata(sql,digest:digest)
        guard let stats=header.stats,let agencies=header.agencies,
              stats.values.flatMap({$0.values}).reduce(0,{$0+$1.count})==header.rows else {throw StoreProblem.damaged}
        var extra=MacLibrary()
        extra.warnings=header.warnings
        extra.agencyCounts=agencies
        var result=PayrollSnapshot(months:header.months,records:[:],extra:extra,stats:stats)
        result.fetchRows={kind,month in
            guard let expected=stats[kind]?[month] else{return []}
            let source=try SQL(url,create:false)
            var rows=[PayrollSnapshot.Row]()
            rows.reserveCapacity(expected.count)
            try source.read("SELECT id,name,rank,place,note,amount,search FROM records WHERE kind=? AND month=? ORDER BY id",bind:{stmt in
                guard sqlite3_bind_int(stmt.handle,1,kind == .salary ? 0:1)==SQLITE_OK else{throw StoreProblem.database}
                try stmt.put(2,month)
            }) {row in
                let amount=sqlite3_column_type(row.handle,5)==SQLITE_NULL ? nil:sqlite3_column_double(row.handle,5)
                rows.append(try PayrollSnapshot.Row(id:Int(sqlite3_column_int64(row.handle,0)),name:row.text(1),rank:row.text(2),place:row.text(3),note:row.text(4),amount:amount,search:row.text(6)))
            }
            guard rows.count==expected.count else{throw StoreProblem.damaged}
            return rows
        }
        result.fetchContractPeriods={
            let source=try SQL(url,create:false)
            let decoder=JSONDecoder()
            var periods=Set<Int>()
            try source.read("SELECT month,payload FROM reports WHERE page=?",bind:{try $0.put(1,Desk.contracts.rawValue)}) {row in
                if try decoder.decode(DeskLine.self,from:row.data(1)).second=="معتمد" {
                    periods.insert(PayrollSnapshot.period(try row.text(0)))
                }
            }
            return periods
        }
        result.fetchLines={page,month in
            let source=try SQL(url,create:false)
            let decoder=JSONDecoder()
            var lines=[DeskLine]()
            try source.read("SELECT payload FROM reports WHERE page=? AND month=? ORDER BY rowid",bind:{stmt in
                try stmt.put(1,page.rawValue)
                try stmt.put(2,month)
            }) {row in
                var line=try decoder.decode(DeskLine.self,from:row.data(0))
                if case let .file(_,path,hash)=line.pdf {line.pdf = .file(archive,path,hash)}
                lines.append(line)
            }
            return lines
        }
        return result
    }

}

struct LocalRevision: Codable, Sendable, Identifiable, Equatable {
    let id:UUID
    let name:String
    let imported:Date
    let digest:String
    let bytes:Int64
    let version:Int
    var databaseDigest:String
    var label:String { imported.formatted(date:.abbreviated,time:.shortened) + " · " + ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }
}

struct LocalHistory: Codable, Sendable, Equatable {
    var current:LocalRevision?
    var previous:LocalRevision?
}

struct LocalSession: Sendable {
    let snapshot:PayrollSnapshot
    let history:LocalHistory
    var rebuilt = false
    var upgraded = false
}

struct PayrollStore: Sendable {
    let root:URL
    static var standard:Self {
        Self(root:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Mahasibi/Library-v1",isDirectory:true))
    }
    private var pointer:URL { root.appendingPathComponent("current.json") }
    private func folder(_ id:UUID) -> URL { root.appendingPathComponent(id.uuidString,isDirectory:true) }
    private func archive(_ id:UUID) -> URL { folder(id).appendingPathComponent("backup.zip") }
    private func database(_ id:UUID) -> URL { folder(id).appendingPathComponent("records.sqlite") }
    private var fm:FileManager { .default }

    private func locked<T>(_ body:() throws -> T) throws -> T {
        try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd = Darwin.open(root.appendingPathComponent("library.lock").path,O_CREAT|O_RDWR|O_NOFOLLOW,0o600)
        guard fd >= 0 else { throw StoreProblem.database }
        defer { Darwin.close(fd) }
        guard flock(fd,LOCK_EX|LOCK_NB) == 0 else { throw StoreProblem.busy }
        defer { flock(fd,LOCK_UN) }
        try Task.checkCancellation()
        // Discard only interrupted staging areas. Never delete a published revision.
        let saved = try history()
        if let folders = try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) {
            for dir in folders {
                guard let id = UUID(uuidString:dir.lastPathComponent), id != saved.current?.id,
                      id != saved.previous?.id, fm.fileExists(atPath:dir.appendingPathComponent(".staging").path) else { continue }
                try? fm.removeItem(at:dir)
            }
        }
        return try body()
    }
    func history() throws -> LocalHistory {
        guard fm.fileExists(atPath:pointer.path) else { return LocalHistory() }
        let data = try Data(contentsOf:pointer)
        guard let history = try? JSONDecoder().decode(LocalHistory.self,from:data),history.current != nil,
              history.current?.id != history.previous?.id else { throw StoreProblem.damaged }
        return history
    }
    private func commit(_ h:LocalHistory) throws {
        let data = try JSONEncoder().encode(h)
        try Task.checkCancellation()
        try data.write(to:pointer,options:.atomic)
    }
    static func digest(_ url:URL,copyTo target:URL? = nil) throws -> String {
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        var output:FileHandle?
        if let target {
            try Data().write(to:target,options:.withoutOverwriting)
            output = try FileHandle(forWritingTo:target)
        }
        defer { try? output?.close() }
        var hasher = SHA256()
        while let chunk = try input.read(upToCount:1<<20),!chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data:chunk)
            try output?.write(contentsOf:chunk)
        }
        try output?.synchronize()
        return hasher.finalize().map { String(format:"%02x",$0) }.joined()
    }

    // لا نبدّل المؤشر إلا بعد نجاح الفحص وإغلاق معاملة SQLite.
    func install(_ source:URL,name:String,expected:UUID?) throws -> LocalSession {
        try locked {
            let old = try history()
            guard old.current?.id == expected else { throw StoreProblem.busy }
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let id = UUID()
            let dir = folder(id), zip = archive(id), db = database(id)
            let info = try source.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard info.isRegularFile == true,let size = info.fileSize, size > 0 else { throw BackupError.notBackup }
            try CheckedArchive.checkSpace(for:UInt64(size),at:root)
            try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            var published = false
            defer { if !published { try? fm.removeItem(at:dir) } }
            let marker = dir.appendingPathComponent(".staging")
            try Data().write(to:marker)
            let digest = try Self.digest(source,copyTo:zip)
            guard try zip.resourceValues(forKeys:[.fileSizeKey]).fileSize == size else { throw BackupError.notBackup }
            if let current = old.current, current.digest == digest,
               let session = try? load(current,history:old) { return session }
            let snapshot = try PayrollSnapshot.open(zip)
            try PayrollDatabase.write(snapshot,to:db,digest:digest)
            let format = try BackupFormat.readVersion(zip)
            let revision = LocalRevision(id:id,name:name,imported:Date(),digest:digest,bytes:Int64(size),version:format,databaseDigest:try Self.digest(db))
            var previous = old.current
            if let last = old.current, (try? Self.digest(archive(last.id))) != last.digest { previous = old.previous }
            let next = LocalHistory(current:revision,previous:previous)
            try commit(next)
            published = true
            try? fm.removeItem(at:marker)
            if let stale = old.previous,stale.id != previous?.id { try? fm.removeItem(at:folder(stale.id)) }
            return LocalSession(snapshot:snapshot,history:next)
        }
    }

    private func load(_ revision:LocalRevision,history h:LocalHistory) throws -> LocalSession {
        let db = database(revision.id),zip = archive(revision.id)
        guard try Self.digest(zip) == revision.digest else { throw StoreProblem.damaged }
        if (try? Self.digest(db)) == revision.databaseDigest {
            try Task.checkCancellation()
            let version=try PayrollDatabase.version(db)
            if version==1 || version==2 {
                // Keep the published file untouched while SQLite edits the clone.
                let fresh=folder(revision.id).appendingPathComponent(UUID().uuidString+".sqlite")
                defer {try? fm.removeItem(at:fresh)}
                try fm.copyItem(at:db,to:fresh)
                try PayrollDatabase.upgrade(fresh,from:version,archive:zip,digest:revision.digest)
                var updated=h
                updated.current?.databaseDigest=try Self.digest(fresh)
                _=try PayrollDatabase.read(fresh,archive:zip,digest:revision.digest)
                try Task.checkCancellation()
                guard Darwin.rename(fresh.path,db.path)==0 else{throw StoreProblem.database}
                try commit(updated)
                let snapshot=try PayrollDatabase.read(db,archive:zip,digest:revision.digest)
                return LocalSession(snapshot:snapshot,history:updated,upgraded:true)
            }
            guard version==3 else{throw StoreProblem.damaged}
            let snapshot=try PayrollDatabase.read(db,archive:zip,digest:revision.digest)
            return LocalSession(snapshot:snapshot,history:h)
        }
        try Task.checkCancellation()
        let snapshot = try PayrollSnapshot.open(zip)
        let fresh = folder(revision.id).appendingPathComponent(UUID().uuidString+".sqlite")
        defer { try? fm.removeItem(at:fresh) }
        try PayrollDatabase.write(snapshot,to:fresh,digest:revision.digest)
        var updated = h
        updated.current?.databaseDigest = try Self.digest(fresh)
        try Task.checkCancellation()
        guard Darwin.rename(fresh.path,db.path) == 0 else { throw StoreProblem.database }
        try commit(updated)
        return LocalSession(snapshot:snapshot,history:updated,rebuilt:true)
    }
    func resume() throws -> LocalSession? {
        try locked {
            let h = try history()
            guard let revision = h.current else { return nil }
            return try load(revision,history:h)
        }
    }
    func restorePrevious(expected:UUID) throws -> LocalSession {
        try locked {
            let h = try history()
            guard h.current?.id == expected,let other = h.previous else { throw StoreProblem.busy }
            let next = LocalHistory(current:other,previous:h.current)
            let result = try load(other,history:next)
            if !result.rebuilt && !result.upgraded { try commit(next) }
            return result
        }
    }
    func export(_ revision:LocalRevision,to destination:URL) throws {
        try locked {
            let h = try history()
            guard h.current?.id == revision.id || h.previous?.id == revision.id else { throw StoreProblem.busy }
            let access = destination.startAccessingSecurityScopedResource()
            defer { if access { destination.stopAccessingSecurityScopedResource() } }
            guard !destination.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path+"/") else { throw StoreProblem.database }
            let staging = try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:destination,create:true)
            defer { try? fm.removeItem(at:staging) }
            let temp = staging.appendingPathComponent("export.zip")
            try CheckedArchive.checkSpace(for:UInt64(revision.bytes),at:staging)
            guard try Self.digest(archive(revision.id),copyTo:temp) == revision.digest,
                  try Self.digest(temp) == revision.digest else { throw StoreProblem.damaged }
            try Task.checkCancellation()
            if fm.fileExists(atPath:destination.path) {
                _ = try fm.replaceItemAt(destination,withItemAt:temp)
            } else { try fm.moveItem(at:temp,to:destination) }
        }
    }
}
private extension BackupFormat {
    static func readVersion(_ file:URL) throws -> Int {
        let zip = try Archive(url:file,accessMode:.read)
        guard let entry = zip["manifest.json"] else { throw BackupError.notBackup }
        return try JSONDecoder().decode(Manifest.self,from:CheckedArchive.data(entry,from:zip,limit:8<<20)).version
    }
}
