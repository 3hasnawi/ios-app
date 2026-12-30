import Foundation
import SQLite3
import CryptoKit
import ZIPFoundation
import Darwin

struct StoreProblem: LocalizedError {
    let errorDescription: String?
    init(_ message:String) { errorDescription = message }
    static let damaged = StoreProblem("تعذّر التحقق من البيانات المحلية. استورد نسخة سليمة.")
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
            case SQLITE_INTERRUPT: try Task.checkCancellation();throw StoreProblem.database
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
    static func build(from archive:URL,to url:URL,digest:String) throws {
        // A large import can leave empty malloc pages charged to the app for hours.
        // Ask Darwin to release unused pages once, after the index transaction.
        defer { _ = malloc_zone_pressure_relief(nil,0) }
        let sql = try SQL(url,create:true)
        try sql.run("""
            PRAGMA trusted_schema=OFF;
            PRAGMA synchronous=FULL;
            PRAGMA journal_mode=DELETE;
            BEGIN IMMEDIATE;
            PRAGMA user_version=4;
            CREATE TABLE metadata(payload BLOB NOT NULL);
            CREATE TABLE records(id INTEGER PRIMARY KEY, kind INTEGER NOT NULL, month TEXT NOT NULL,
                name TEXT NOT NULL, rank TEXT NOT NULL, place TEXT NOT NULL, note TEXT NOT NULL, amount REAL, search TEXT NOT NULL);
            CREATE TABLE reports(page TEXT NOT NULL, month TEXT NOT NULL, payload BLOB NOT NULL);
            """)
        do {
            let insert = try sql.statement("INSERT INTO records VALUES(?,?,?,?,?,?,?,?,?)")
            var count = 0, lines = 0
            let encoder = JSONEncoder()
            let report = try sql.statement("INSERT INTO reports VALUES(?,?,?)")
            func writeReports(_ library:MacLibrary)throws {
                for (page,months) in library.pages {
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
            }
            let snapshot=try PayrollSnapshot.scan(archive,rowLimit:0,hashCache:archive.appendingPathExtension("hashes"),consume:{kind,month,row in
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
            },flush:{library in
                try writeReports(library)
                library.pages.removeAll()
            })
            try writeReports(snapshot.extra)
            try sql.run("CREATE TABLE person_lookup(name TEXT NOT NULL, payload BLOB NOT NULL)")
            let lookup=try sql.statement("INSERT INTO person_lookup VALUES(?,?)")
            for (name,items) in snapshot.extra.personLookups {
                try Task.checkCancellation()
                try lookup.put(1,name)
                try lookup.put(2,encoder.encode(items))
                try lookup.finish()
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
    // Only private book transactions may retain the verified payroll index.
    // External restores always take the normal full import path.
    static func updateBooks(_ db:URL,previous:LocalRevision,base:URL,zip:URL,digest:String,receipt:URL,page:Desk)throws {
        let old=try Archive(url:base,accessMode:.read)
        let prior=try CheckedArchive.Index(old,backupURL:base)
        let before=try PayrollSnapshot.validatedManifest(old,prior)
        let archive=try Archive(url:zip,accessMode:.read)
        let index=try CheckedArchive.Index(archive,backupURL:zip)
        let manifest=try PayrollSnapshot.validatedManifest(archive,index)
        guard manifest.version==17, before.version==17,manifest.months==before.months,
              manifest.employees==before.employees,manifest.deductions==before.deductions,
              manifest.staff==before.staff,manifest.payrollDigest==before.payrollDigest,
              manifest.refundBatchCount==before.refundBatchCount,manifest.hasRefundDraft==before.hasRefundDraft,
              page == .trust || page == .archive || page == .custom || page == .refunds || page == .bank || page == .transfers else{throw StoreProblem.damaged}
        if page == .trust {
            guard before.contentVersion==manifest.contentVersion,
                  before.salaryTrustEntries==manifest.salaryTrustEntries,
                  before.approvalCount==manifest.approvalCount else{throw StoreProblem.damaged}
        }
        func changed(_ path:String)->Bool {
            if path=="manifest.json" {return true}
            if page == .trust {return path=="salary-trust.plist"}
            if page == .refunds {return path=="refunds.jsonl"}
            if page == .archive {return path.hasPrefix("books/")}
            return path=="settings.json" || path=="ledger-parts.json" || path.hasPrefix("ledger-part-")
        }
        // The helper checks the base SHA before patching, reuses only unchanged
        // entries and supplies hashes bound to the new manifest. The caller
        // independently verifies the entire staged ZIP against its receipt.
        let fingerprints=try JSONDecoder().decode([String:Data].self,from:Data(contentsOf:receipt))
        var support=SHA256()
        guard prior.entries.allSatisfy({changed($0.path) || index[$0.path] != nil}) else{throw StoreProblem.damaged}
        for item in index.entries.sorted(by:{$0.path<$1.path}) where item.path != "manifest.json" {
            let name=item.path
            if !changed(name) {
                guard let original=prior[name],original.uncompressedSize==item.uncompressedSize,
                      original.checksum==item.checksum else{throw StoreProblem.damaged}
            }
            if name=="employees.jsonl" {continue}
            guard let value=fingerprints[name],value.count==32 else{throw StoreProblem.damaged}
            support.update(data:Data(name.utf8))
            support.update(data:Data([0]))
            support.update(data:value)
        }
        guard Data(support.finalize())==manifest.supportingDigest else{throw StoreProblem.damaged}
        let sql=try SQL(db,create:true)
        let previousHeader=try metadata(sql,digest:previous.digest)
        var verifiedPDFs=[String:(Data,Decimal)]()
        if page == .archive {
            let decoder=JSONDecoder()
            try sql.read("SELECT payload FROM reports WHERE page='archive'"){row in
                let line=try decoder.decode(DeskLine.self,from:row.data(0))
                if case let .file(_,path,hash?)=line.pdf,let pages=line.value {
                    verifiedPDFs[path]=(hash,pages)
                }
            }
        }
        var library=MacLibrary()
        // Movements and tax deposits come from the same ledger. Refresh both atomically.
        try library.load(zip,archive,index,fingerprints,manifest,bookPage:page,verifiedPDFs:verifiedPDFs)
        try sql.run("PRAGMA trusted_schema=OFF; PRAGMA synchronous=FULL; BEGIN IMMEDIATE")
        do {
            var count=previousHeader.lines
            let encoder=JSONEncoder()
            // ChangeApproval also refreshes contract settlements and bank tax deposits.
            let affected:[Desk] = page == .transfers ? [.transfers,.grouped,.deferred,.contracts,.bank,.tax]
                : (page == .bank ? [.bank,.tax] : [page])
            for page in affected {
                let remove=try sql.statement("DELETE FROM reports WHERE page=?")
                try remove.put(1,page.rawValue)
                try remove.finish()
                count-=Int(sqlite3_changes(sql.db))
                let insert=try sql.statement("INSERT INTO reports VALUES(?,?,?)")
                for (month,rows) in library.pages[page] ?? [:] {
                    for row in rows {
                        try Task.checkCancellation()
                        try insert.put(1,page.rawValue)
                        try insert.put(2,month)
                        try insert.put(3,encoder.encode(row))
                        try insert.finish()
                        count+=1
                    }
                }
            }
            guard count<=1_500_000 else{throw StoreProblem.damaged}
            var months=previousHeader.months
            if page == .archive || page == .bank || page == .transfers {
                var all=Set(manifest.months)
                try sql.read("SELECT DISTINCT month FROM reports WHERE month<>''"){all.insert(try $0.text(0))}
                months=all.sorted{
                    let a=PayrollSnapshot.period($0), b=PayrollSnapshot.period($1)
                    return a==b ? $0<$1 : a>b
                }
            }
            let header=Header(digest:digest,months:months,warnings:previousHeader.warnings,
                              rows:previousHeader.rows,lines:count,stats:previousHeader.stats,agencies:previousHeader.agencies)
            let update=try sql.statement("UPDATE metadata SET payload=?")
            try update.put(1,encoder.encode(header))
            try update.finish()
            try Task.checkCancellation()
            try sql.run("COMMIT")
        } catch {try? sql.run("ROLLBACK");throw error}
    }

    static func hasPersonLookup(_ url:URL)throws->Bool {
        let sql=try SQL(url,create:false)
        var found=false
        try sql.read("SELECT 1 FROM sqlite_master WHERE type='table' AND name='person_lookup'"){_ in found=true}
        return found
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
            if version < 4 || header.stats==nil || header.agencies==nil {
                var stats=[PayrollSnapshot.Kind:[String:MonthStats]]()
                var agencies=[String:Int](),places=Set<String>(),count=0
                var lastMonth="",lastKind:PayrollSnapshot.Kind = .salary
                var n=0,missing=0,inactive=0,total=Decimal.zero
                func flush(){
                    guard n>0 else{return}
                    stats[lastKind,default:[:]][lastMonth]=MonthStats(count:n-inactive,missing:missing,total:total,inactive:inactive)
                    if lastKind == .deduction {agencies[lastMonth]=places.count}
                    places.removeAll(keepingCapacity:true)
                    n=0;missing=0;inactive=0;total=0
                }
                try sql.read("SELECT kind,month,amount,place,note FROM records ORDER BY kind,month,id"){row in
                    let kind:PayrollSnapshot.Kind=sqlite3_column_int(row.handle,0)==0 ? .salary:.deduction
                    let month=try row.text(1)
                    if kind != lastKind || month != lastMonth {flush();lastKind=kind;lastMonth=month}
                    n+=1;count+=1
                    if sqlite3_column_type(row.handle,2)==SQLITE_NULL {
                        if kind == .deduction,MonthStats.isInactive(try row.text(4)) {inactive+=1;return}
                        missing+=1
                    }
                    else {total+=MonthStats.decimal(sqlite3_column_double(row.handle,2))}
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
            try sql.run("PRAGMA user_version=4; COMMIT")
        }catch{try? sql.run("ROLLBACK");throw error}
    }

    static func read(_ url:URL,archive:URL,digest:String) throws -> PayrollSnapshot {
        let sql=try SQL(url,create:false)
        let header=try metadata(sql,digest:digest)
        guard let stats=header.stats,let agencies=header.agencies,
              stats.values.flatMap({$0.values}).reduce(0,{$0+$1.storedCount})==header.rows else {throw StoreProblem.damaged}
        var extra=MacLibrary()
        extra.warnings=header.warnings
        extra.agencyCounts=agencies
        var result=PayrollSnapshot(months:header.months,records:[:],extra:extra,stats:stats)
        result.fetchRows={kind,month,term,rank in
            guard let expected=stats[kind]?[month] else{return []}
            let source=try SQL(url,create:false)
            var rows=[PayrollSnapshot.Row]()
            // Filter normalized keys inside SQLite before materializing Swift rows.
            if term.isEmpty && rank==nil{rows.reserveCapacity(expected.storedCount)}
            var scanned=0
            var rankMatches=[String:Bool]()
            let predicate=term.isEmpty ? "":" AND instr(search,?)>0"
            sqlite3_progress_handler(source.db,2000,{_ in Task.isCancelled ? 1:0},nil)
            try source.read("SELECT id,name,rank,place,note,amount,search FROM records WHERE kind=? AND month=?"+predicate+" ORDER BY id",bind:{stmt in
                guard sqlite3_bind_int(stmt.handle,1,kind == .salary ? 0:1)==SQLITE_OK else{throw StoreProblem.database}
                try stmt.put(2,month)
                if !term.isEmpty{try stmt.put(3,term)}
            }) {row in
                scanned+=1
                let rawRank=try row.text(2)
                if let rank {
                    // Test the rank before decoding the rest of a nonmatching record.
                    let matches=rankMatches[rawRank] ?? (rawRank.trimmingCharacters(in:.whitespacesAndNewlines)==rank)
                    if rankMatches.count<128 {rankMatches[rawRank]=matches}
                    guard matches else{return}
                }
                let amount=sqlite3_column_type(row.handle,5)==SQLITE_NULL ? nil:sqlite3_column_double(row.handle,5)
                rows.append(try PayrollSnapshot.Row(id:Int(sqlite3_column_int64(row.handle,0)),name:row.text(1),rank:rawRank,place:row.text(3),note:row.text(4),amount:amount,search:row.text(6)))
            }
            guard !term.isEmpty || scanned==expected.storedCount else{throw StoreProblem.damaged}
            return rows
        }
        result.fetchPersonLookups={
            let source=try SQL(url,create:false)
            let decoder=JSONDecoder()
            var items=[String:Set<PersonLookup>]()
            try source.read("SELECT name,payload FROM person_lookup"){row in
                items[try row.text(0)]=try decoder.decode(Set<PersonLookup>.self,from:row.data(1))
            }
            return items
        }
        result.fetchPersonSeeds={
            let source=try SQL(url,create:false)
            sqlite3_progress_handler(source.db,2000,{_ in Task.isCancelled ? 1:0},nil)
            var seeds=[PayrollSnapshot.PersonSeed]()
            let decoder=JSONDecoder()
            try source.read("SELECT page,payload FROM reports WHERE page IN ('people','trust','leave')") { row in
                let page=try row.text(0)
                let staff=page=="people"
                let line=try decoder.decode(DeskLine.self,from:row.data(1))
                if page=="leave" {
                    seeds.append((.leave,line.first,line.second,"","",[line]))
                } else {
                    seeds.append((staff ? .people:.trust,line.first,staff ? line.second:"",staff ? line.third:"",staff ? line.last:"",[]))
                }
            }
            try source.read("SELECT DISTINCT kind,name FROM records WHERE name<>''") { row in
                seeds.append((sqlite3_column_int(row.handle,0)==0 ? .salary:.deduction,try row.text(1),"","","",[]))
            }
            return seeds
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
    var bookDigest:String? { version == 17 ? digest:nil }
    var standaloneTrust:Bool?
    var sections:LocalSections?
    var sectionFolder:String?
    var databaseDigest:String
    var label:String { imported.formatted(date:.abbreviated,time:.shortened) + " · " + ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }
}

struct LocalHistory: Codable, Sendable, Equatable {
    var current:LocalRevision?
    // Decoded only to migrate older installations after verifying their current archive.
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
    func archive(_ id:UUID) -> URL { folder(id).appendingPathComponent("backup.zip") }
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
        // A crash can leave staging or retired folders. Never delete a referenced revision.
        let folders=try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
        let saved=try verifiedPointer(folders)
        for dir in folders {
            guard let id=UUID(uuidString:dir.lastPathComponent),
                  id != saved.current?.id, id != saved.previous?.id else {continue}
            let draft=fm.fileExists(atPath:dir.appendingPathComponent(".staging").path)
            let retired=fm.fileExists(atPath:dir.appendingPathComponent(".retired").path)
            if draft || (saved.current != nil && retired) {try? fm.removeItem(at:dir)}
        }
        return try body()
    }
    // Only metadata is redundant. Never select a draft, a retired revision or
    // the newest of several candidates. Caller holds the library lock.
    private func receipt(_ id:UUID)->URL {folder(id).appendingPathComponent("revision.json")}
    private func verifiedPointer(_ folders:[URL])throws->LocalHistory {
        let missing = !fm.fileExists(atPath:pointer.path)
        if !missing {
            do {return try history()} catch is StoreProblem {}
        }
        let published=folders.filter {
            UUID(uuidString:$0.lastPathComponent) != nil &&
            !fm.fileExists(atPath:$0.appendingPathComponent(".staging").path)
        }
        if missing && published.isEmpty {return LocalHistory()}
        let candidates=published.filter { !fm.fileExists(atPath:$0.appendingPathComponent(".retired").path) }
        guard candidates.count==1,let dir=candidates.first,
              let id=UUID(uuidString:dir.lastPathComponent),
              try dir.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink==false,
              let metadata=try? receipt(id).resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              metadata.isRegularFile==true,metadata.isSymbolicLink==false,
              let length=metadata.fileSize,length<=65536,
              let data=try? Data(contentsOf:receipt(id)),
              let revision=try? JSONDecoder().decode(LocalRevision.self,from:data),revision.id==id,
              revision.bytes>0,let info=try? archive(id).resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              info.isRegularFile==true,info.isSymbolicLink==false,info.fileSize.map(Int64.init)==revision.bytes,
              try Self.digest(archive(id))==revision.digest else {throw StoreProblem.damaged}
        try verifySections(revision)
        let restored=LocalHistory(current:revision)
        try commit(restored)
        return restored
    }
    private func sectionsURL(_ revision:LocalRevision)throws->URL {
        guard let name=revision.sectionFolder,let uuid=UUID(uuidString:name),uuid.uuidString==name else {throw StoreProblem.damaged}
        return folder(revision.id).appendingPathComponent("sections-"+name,isDirectory:true)
    }
    private func verifySections(_ revision:LocalRevision)throws {
        guard (revision.sections != nil)==(revision.sectionFolder != nil) else{throw StoreProblem.damaged}
        try revision.sections?.verify(sectionsURL(revision),bytes:revision.bytes,digest:revision.digest)
    }
    private func stageSections(_ revision:inout LocalRevision)throws {
        revision.sectionFolder=UUID().uuidString
        let path=try sectionsURL(revision)
        revision.sections=try LocalSections.stage(archive(revision.id),bytes:revision.bytes,at:path)
        if revision.sections==nil {revision.sectionFolder=nil}
    }
    private func materialize(_ revision:LocalRevision,to url:URL)throws {
        if let layout=revision.sections {
            try layout.assemble(sectionsURL(revision),bytes:revision.bytes,to:url)
        } else {
            guard revision.sectionFolder==nil else{throw StoreProblem.damaged}
            try cloneForBook(archive(revision.id),to:url)
        }
    }
    private func saveReceipt(_ revision:LocalRevision)throws {
        let data=try JSONEncoder().encode(revision)
        let url=receipt(revision.id)
        if let prior=try? Data(contentsOf:url),let saved=try? JSONDecoder().decode(LocalRevision.self,from:prior),saved==revision {return}
        try data.write(to:url,options:.atomic)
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
        while let chunk = try autoreleasepool(invoking: {try input.read(upToCount:1<<20)}), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data:chunk)
            try output?.write(contentsOf:chunk)
        }
        try output?.synchronize()
        return hasher.finalize().map { String(format:"%02x",$0) }.joined()
    }

    // لا نبدّل المؤشر إلا بعد نجاح الفحص وإغلاق معاملة SQLite.
    // Index a downloaded ZIP in a private directory. No lock on the user's
    // open library is held during decompression, verification or SQL writes.
    final class Incoming:Sendable {
        fileprivate let directory:URL
        fileprivate let revision:LocalRevision
        init(file:URL,name:String,digest:String? = nil)throws{
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("Mahasibi-restore-"+UUID().uuidString,isDirectory:true)
            let staging=PayrollStore(root:root)
            do{
                let session=try staging.install(file,name:name,expected:nil)
                guard let current=session.history.current,digest == nil || current.digest==digest else{throw StoreProblem.damaged}
                try Task.checkCancellation()
                directory=root;revision=current
            }catch{
                try? FileManager.default.removeItem(at:root)
                throw error
            }
        }
        deinit{try? FileManager.default.removeItem(at:directory)}
    }

    static func verifyForUpload(_ file:URL, digest:String) throws {
        let probe = try Incoming(file:file,name:"upload.zip",digest:digest)
        let isolated = PayrollStore(root:probe.directory)
        let revision = probe.revision
        let db = isolated.database(revision.id)
        guard try Self.digest(db) == revision.databaseDigest,
              try PayrollDatabase.hasPersonLookup(db) else { throw StoreProblem.damaged }
        _ = try PayrollDatabase.read(db, archive:isolated.archive(revision.id), digest:digest)
        try Task.checkCancellation()
        guard try Self.digest(file) == digest else { throw StoreProblem.damaged }
        withExtendedLifetime(probe) {}
    }

    func reviewTrust(_ incoming:Incoming, current:LocalRevision?) throws -> TrustRestoreReview {
        guard let current, current.digest != incoming.revision.digest else {
            return try TrustRestoreReview(current:nil,incoming:nil)
        }
        let local = try locked {
            guard try history().current == current else {throw StoreProblem.busy}
            return try restoreInventory(current)
        }
        let other = PayrollStore(root:incoming.directory)
        return try TrustRestoreReview(local:local,replacement:other.restoreInventory(incoming.revision))
    }

    private func restoreInventory(_ revision:LocalRevision) throws -> RestoreInventory {
        let file=archive(revision.id), db=database(revision.id)
        guard try Self.digest(file)==revision.digest, try Self.digest(db)==revision.databaseDigest else {throw StoreProblem.damaged}
        var inventory=try RestoreInventory.archive(file)
        let sql=try SQL(db,create:false)
        try sql.read("SELECT kind,month,name,rank,place,note,amount FROM records") { row in
            let amount=sqlite3_column_type(row.handle,6)==SQLITE_NULL ? nil : sqlite3_column_double(row.handle,6)
            try inventory.payroll(row.text(1),deduction:sqlite3_column_int(row.handle,0)==1,
                name:row.text(2),rank:row.text(3),place:row.text(4),note:row.text(5),amount:amount)
        }
        return inventory
    }

    func accept(_ incoming:Incoming,expected:UUID?,reviewedDigest:String? = nil)throws->LocalSession{
        try locked{
            let old=try history()
            guard old.current?.id==expected else{throw StoreProblem("تغيّرت البيانات أثناء التنزيل. احتفظنا بالتعديلات المحلية.")}
            if let reviewedDigest, old.current?.digest != reviewedDigest { throw StoreProblem.busy }
            let revision=incoming.revision
            if let current=old.current,current.digest==revision.digest,
               let session=try? load(current,history:old){return try migrate(session)}
            let staged=PayrollStore(root:incoming.directory).folder(revision.id)
            let destination=folder(revision.id)
            try Data().write(to:staged.appendingPathComponent(".staging"))
            try fm.moveItem(at:staged,to:destination)
            var published=false
            defer{if !published{try? fm.removeItem(at:destination)}}
            try verifySections(revision)
            guard try Self.digest(archive(revision.id))==revision.digest,
                  try Self.digest(database(revision.id))==revision.databaseDigest else{throw StoreProblem.damaged}
            try Task.checkCancellation()
            // Rebind lazy queries and document references to the final paths.
            let snapshot=try PayrollDatabase.read(database(revision.id),archive:archive(revision.id),digest:revision.digest)
            let next=LocalHistory(current:revision)
            try publish(next,replacing:old)
            published=true
            try? fm.removeItem(at:destination.appendingPathComponent(".staging"))
            return LocalSession(snapshot:snapshot,history:next)
        }
    }

    static let writing=Notification.Name("Mahasibi.storeWriting")
    // On APFS a clone shares unchanged pages without sharing writable files.
    private func cloneForBook(_ source:URL,to target:URL)throws {
        if clonefile(source.path,target.path,0) != 0 {try fm.copyItem(at:source,to:target)}
    }

    // The reports-only index stores payroll cash rows, never ledger entries.
    // The next worker validates the module IDs and database hash before reuse
    // and reads the new ledger directly from the verified archive.
    private func reusePayrollReports(from previous:LocalRevision,to dir:URL,digest:String)throws {
        let source=folder(previous.id).appendingPathComponent("reports.db")
        let marker=try String(contentsOf:source.appendingPathExtension("stamp"),encoding:.utf8)
        var parts=marker.components(separatedBy:" ")
        guard parts.count==4,parts[2]==previous.digest else{return}
        let target=dir.appendingPathComponent("reports.db")
        try cloneForBook(source,to:target)
        parts[2]=digest
        try parts.joined(separator:" ").write(to:target.appendingPathExtension("stamp"),atomically:true,encoding:.utf8)
    }

    // Check the disposable database clone while the helper prepares the ZIP.
    // Publication still requires both receipts and the same live revision.
    func editBook(_ output:URL,name:String,revision:LocalRevision,page:Desk,change:()throws->Void)throws->LocalSession {
        guard revision.bookDigest != nil else {
            try change()
            try Task.checkCancellation()
            return try install(output,name:name,expected:revision.id)
        }
        let temp=output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let ready=temp.appendingPathExtension("verified")
        let group=DispatchGroup()
        DispatchQueue.global(qos:.userInitiated).async(group:group) {
            do {
                try cloneForBook(database(revision.id),to:temp)
                guard try Self.digest(temp)==revision.databaseDigest,
                      try PayrollDatabase.version(temp)==4 else{return}
                try fm.moveItem(at:temp,to:ready)
            } catch { /* The normal import path can rebuild a missing index. */ }
        }
        defer {
            group.wait()
            try? fm.removeItem(at:temp)
            try? fm.removeItem(at:ready)
        }
        try change()
        group.wait()
        try Task.checkCancellation()
        let verified=fm.fileExists(atPath:ready.path) ? ready:nil
        return try install(output,name:name,expected:revision.id,bookPage:page,verifiedIndex:verified)
    }

    func install(_ source:URL,name:String,expected:UUID?,bookPage:Desk?=nil) throws -> LocalSession {
        try install(source,name:name,expected:expected,bookPage:bookPage,verifiedIndex:nil)
    }
    private func install(_ source:URL,name:String,expected:UUID?,bookPage:Desk?,verifiedIndex:URL?) throws -> LocalSession {
        try locked {
            NotificationCenter.default.post(name:Self.writing,object:root,userInfo:["active":true])
            defer{NotificationCenter.default.post(name:Self.writing,object:root,userInfo:["active":false])}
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
            let digest:String
            // A payment that grows beyond the standalone limit is rewritten and indexed in full.
            let fullTrust = bookPage == .trust && !fm.fileExists(atPath:source.appendingPathExtension("sha256").path)
            if fullTrust {
                let archive=try Archive(url:source,accessMode:.read)
                guard archive["salary-trust.plist"]?.uncompressedSize==0 else{throw StoreProblem.damaged}
            }
            let bookReceipt = bookPage != nil && old.current?.bookDigest != nil && !fullTrust
            if bookReceipt {
                let expectedHash=try String(contentsOf:source.appendingPathExtension("sha256"),encoding:.utf8).lowercased()
                try cloneForBook(source,to:zip)
                // This is a private immutable clone. Check it against the worker's
                // receipt once, before parsing. Only the SQLite clone changes below.
                digest=try Self.digest(zip)
                guard digest==expectedHash else{throw StoreProblem.damaged}
            } else {
                digest=try Self.digest(source,copyTo:zip)
            }
            guard try zip.resourceValues(forKeys:[.fileSizeKey]).fileSize == size else { throw BackupError.notBackup }
            if let current = old.current, current.digest == digest,
               let session = try? load(current,history:old) { return try migrate(session) }
            let format = try BackupFormat.readVersion(zip)
            let snapshot:PayrollSnapshot
            if bookReceipt,let page=bookPage,let current=old.current,current.bookDigest != nil,format==17,
               let verifiedIndex {
                try fm.moveItem(at:verifiedIndex,to:db)
                try PayrollDatabase.updateBooks(db,previous:current,base:archive(current.id),zip:zip,digest:digest,receipt:source.appendingPathExtension("hashes"),page:page)
                snapshot=try PayrollDatabase.read(db,archive:zip,digest:digest)
                if page == .trust {try? reusePayrollReports(from:current,to:dir,digest:digest)}
                try? fm.copyItem(at:source.appendingPathExtension("hashes"),to:zip.appendingPathExtension("hashes"))
            } else {
                try autoreleasepool {try PayrollDatabase.build(from:zip,to:db,digest:digest)}
                snapshot=try PayrollDatabase.read(db,archive:zip,digest:digest)
            }
            var revision = LocalRevision(id:id,name:name,imported:Date(),digest:digest,bytes:Int64(size),version:format,standaloneTrust:try Self.hasStandaloneTrust(zip),databaseDigest:try Self.digest(db))
            try stageSections(&revision)
            if !bookReceipt {guard try Self.digest(zip)==digest else{throw StoreProblem.damaged}}
            try Task.checkCancellation()
            try saveReceipt(revision)
            let next=LocalHistory(current:revision)
            try publish(next,replacing:old)
            published = true
            try? fm.removeItem(at:marker)
            return LocalSession(snapshot:snapshot,history:next)
        }
    }

    private static func hasStandaloneTrust(_ url:URL)throws->Bool {
        let zip=try Archive(url:url,accessMode:.read)
        return (zip["salary-trust.plist"]?.uncompressedSize ?? 0)>0
    }

    private func load(_ revision:LocalRevision,history h:LocalHistory) throws -> LocalSession {
        let db = database(revision.id),zip = archive(revision.id)
        try verifySections(revision)
        guard try Self.digest(zip) == revision.digest else { throw StoreProblem.damaged }
        // Older derived indexes lack the search fields. Reuse the verified archive
        // and atomic rebuild below once, keeping the original ZIP unchanged.
        if (try? Self.digest(db)) == revision.databaseDigest, try PayrollDatabase.hasPersonLookup(db) {
            try Task.checkCancellation()
            let version=try PayrollDatabase.version(db)
            if (1...3).contains(version) {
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
            guard version==4 else{throw StoreProblem.damaged}
            let snapshot=try PayrollDatabase.read(db,archive:zip,digest:revision.digest)
            return LocalSession(snapshot:snapshot,history:h)
        }
        try Task.checkCancellation()
        let fresh = folder(revision.id).appendingPathComponent(UUID().uuidString+".sqlite")
        defer { try? fm.removeItem(at:fresh) }
        try autoreleasepool {try PayrollDatabase.build(from:zip,to:fresh,digest:revision.digest)}
        _=try PayrollDatabase.read(fresh,archive:zip,digest:revision.digest)
        var updated = h
        updated.current?.databaseDigest = try Self.digest(fresh)
        try Task.checkCancellation()
        guard Darwin.rename(fresh.path,db.path) == 0 else { throw StoreProblem.database }
        try commit(updated)
        return LocalSession(snapshot:try PayrollDatabase.read(db,archive:zip,digest:revision.digest),history:updated,rebuilt:true)
    }
    private func publish(_ next:LocalHistory,replacing old:LocalHistory)throws{
        let retired=[old.current,old.previous].compactMap{$0?.id}.filter{$0 != next.current?.id}
        for id in retired where fm.fileExists(atPath:folder(id).path){
            try Data().write(to:folder(id).appendingPathComponent(".retired"),options:.atomic)
        }
        try commit(next)
        // The pointer is durable before removal. Any interrupted cleanup retries under the lock.
        for id in retired{try? fm.removeItem(at:folder(id))}
    }
    private func migrate(_ loaded:LocalSession)throws->LocalSession{
        guard loaded.history.previous != nil else{return loaded}
        let next=LocalHistory(current:loaded.history.current)
        try publish(next,replacing:loaded.history)
        return LocalSession(snapshot:loaded.snapshot,history:next,rebuilt:loaded.rebuilt,upgraded:loaded.upgraded)
    }
    func resume() throws -> LocalSession? {
        try locked {
            let h = try history()
            guard let revision = h.current else { return nil }
            var result=try migrate(load(revision,history:h))
            if var current=result.history.current,current.standaloneTrust == nil {
                current.standaloneTrust=try Self.hasStandaloneTrust(archive(current.id))
                try stageSections(&current)
                let upgraded=LocalHistory(current:current)
                try saveReceipt(current)
                try commit(upgraded)
                result=LocalSession(snapshot:result.snapshot,history:upgraded,rebuilt:result.rebuilt,upgraded:true)
            }
            if let current=result.history.current {
                // Backfill previous installations after verifying the archive.
                try? saveReceipt(current)
                for marker in [".staging",".retired"] {
                    let url=folder(current.id).appendingPathComponent(marker)
                    if fm.fileExists(atPath:url.path){try? fm.removeItem(at:url)}
                }
            }
            return result
        }
    }
    // The book helper checks the exact digest before opening this private copy.
    func bookCopy(_ revision:LocalRevision,to destination:URL)throws{
        guard revision.bookDigest != nil else {return try reportCopy(revision,to:destination)}
        try locked {
            guard try history().current==revision else {throw StoreProblem.busy}
            let url=archive(revision.id)
            try materialize(revision,to:destination)
            let cache=url.appendingPathExtension("hashes")
            if let size=try? cache.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=8<<20 {
                try? fm.copyItem(at:cache,to:destination.appendingPathExtension("hashes"))
            }
        }
    }

    // Private report copies never leave the sandbox. On APFS copyItem can
    // clone the immutable file; authenticate that copy before the worker opens it.
    func reportCopy(_ revision:LocalRevision,to destination:URL)throws{
        try locked{
            let h=try history()
            guard h.current==revision else{throw StoreProblem.busy}
            try materialize(revision,to:destination)
            guard try Self.digest(destination)==revision.digest else{throw StoreProblem.damaged}
        }
    }
    struct ExportReceipt: Sendable {
        let digest: String
        let bytes: Int64
    }

    // Snapshot under the lock, then compress outside it. Internal engine copies,
    // including local edits, continue to use export() without recompression.
    func exportBackup(_ revision: LocalRevision, to destination: URL, requireNew: Bool = false) throws -> ExportReceipt {
        let copy = try TemporaryBackup()
        defer { withExtendedLifetime(copy) {} }
        try export(revision, to: copy.url)
        let access = destination.startAccessingSecurityScopedResource()
        defer { if access { destination.stopAccessingSecurityScopedResource() } }
        guard !destination.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path+"/") else { throw StoreProblem.database }
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: staging) }
        try CheckedArchive.checkSpace(for: UInt64(revision.bytes), at: staging)
        let temp = staging.appendingPathComponent("backup.zip")
        let source = try Archive(url: copy.url, accessMode: .read)
        let index = try CheckedArchive.Index(source, backupURL: copy.url)
        var hashes = [String: Data]()
        try StrongBackupZIP.create(at: temp) { output in
            for entry in index.entries {
                var hash = SHA256()
                try output.add(entry.path, size: entry.uncompressedSize) { consume in
                    try CheckedArchive.consume(entry, from: source, limit: entry.uncompressedSize) { data in
                        hash.update(data: data)
                        try consume(data)
                    }
                }
                hashes[entry.path] = Data(hash.finalize())
            }
        }
        guard let size = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw StoreProblem.damaged }
        let receipt: ExportReceipt
        if Int64(size) >= revision.bytes {
            // Already optimised ZIPs and scanned PDFs can grow when recompressed.
            try fm.removeItem(at: temp)
            try cloneForBook(copy.url, to: temp)
            receipt = ExportReceipt(digest: revision.digest, bytes: revision.bytes)
        } else {
            let packed = try Archive(url: temp, accessMode: .read)
            let result = try CheckedArchive.Index(packed, backupURL: temp)
            guard result.entries.count == hashes.count else { throw StoreProblem.damaged }
            for item in result.entries {
                guard let original = index[item.path], original.uncompressedSize == item.uncompressedSize else { throw StoreProblem.damaged }
                var hash = SHA256()
                try CheckedArchive.consume(item, from: packed, limit: original.uncompressedSize) { hash.update(data: $0) }
                guard hashes[item.path] == Data(hash.finalize()) else { throw StoreProblem.damaged }
            }
            receipt = ExportReceipt(digest: try Self.digest(temp), bytes: Int64(size))
        }
        try Self.verifyForUpload(temp, digest: receipt.digest)
        try locked {
            guard try history().current == revision else { throw StoreProblem.busy }
            try Task.checkCancellation()
            if fm.fileExists(atPath: destination.path) {
                guard !requireNew else { throw StoreProblem("اختر اسماً جديداً لنسخة الرجوع. لم يتم الاسترجاع.") }
                _ = try fm.replaceItemAt(destination, withItemAt: temp)
            } else { try fm.moveItem(at: temp, to: destination) }
            if requireNew, try Self.digest(destination) != receipt.digest { throw StoreProblem.damaged }
        }
        return receipt
    }

    func export(_ revision:LocalRevision,to destination:URL,verifyContents:Bool=false) throws {
        try locked {
            let h = try history()
            guard h.current == revision else { throw StoreProblem.busy }
            let access = destination.startAccessingSecurityScopedResource()
            defer { if access { destination.stopAccessingSecurityScopedResource() } }
            guard !destination.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path+"/") else { throw StoreProblem.database }
            let staging = try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:destination,create:true)
            defer { try? fm.removeItem(at:staging) }
            let temp = staging.appendingPathComponent("export.zip")
            try CheckedArchive.checkSpace(for:UInt64(revision.bytes),at:staging)
            if revision.sections != nil {
                guard try Self.digest(archive(revision.id))==revision.digest else {throw StoreProblem.damaged}
            }
            try materialize(revision,to:temp)
            guard try Self.digest(temp) == revision.digest else { throw StoreProblem.damaged }
            if verifyContents { try Self.verifyForUpload(temp,digest:revision.digest) }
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
