import Foundation
import SQLite3

nonisolated struct ArchivePageHit: Identifiable, Sendable {
    let book: UUID
    let digest: String
    let page: Int
    let snippet: String
    var id: String { "\(book)/\(page)" }
}

/// الفهرس محلي مشتق من PDF. اكتمال الكتاب وبصمته يُحفظان في معاملة واحدة.
nonisolated final class ArchivePageIndex {
    private let db: OpaquePointer
    private var trigram = false
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ArchiveSearch")) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let result = sqlite3_open(directory.appendingPathComponent("archive-pages-v1.db").path, &handle)
        guard result == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw CocoaError(.fileWriteUnknown)
        }
        db = handle
        sqlite3_busy_timeout(db, 5000)
        try run("PRAGMA journal_mode=WAL")
        try run("CREATE TABLE IF NOT EXISTS books(id TEXT PRIMARY KEY,digest TEXT NOT NULL)")
        do {
            try run("CREATE VIRTUAL TABLE IF NOT EXISTS pages USING fts5(id UNINDEXED,n UNINDEXED,body UNINDEXED,words,tokenize='trigram')")
        } catch {
            try run("CREATE TABLE IF NOT EXISTS pages(id TEXT,n INTEGER,body TEXT,words TEXT)")
            try run("CREATE INDEX IF NOT EXISTS page_book ON pages(id)")
        }
        try run("SELECT sql FROM sqlite_master WHERE name='pages'") { row in
            self.trigram = self.string(row, 0).contains("fts5")
        }
        var version = 0
        try run("PRAGMA user_version") { version = Int(sqlite3_column_int($0,0)) }
        if version == 0 {
            // نحدّث نص البحث المخزّن من دون إعادة قراءة الصور أو تغيير ملف الكتاب.
            guard sqlite3_create_function_v2(db,"archive_amounts",1,SQLITE_UTF8 | SQLITE_DETERMINISTIC,nil,{ ctx,_,values in
                guard let value = values?[0], let bytes = sqlite3_value_text(value) else { sqlite3_result_null(ctx); return }
                let folded = ArchivePageIndex.amounts(String(cString:bytes))
                sqlite3_result_text(ctx,folded,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
            },nil,nil,nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
            try run("BEGIN IMMEDIATE")
            do {
                try run("UPDATE pages SET words=archive_amounts(words) WHERE words GLOB '*[0-9]*' AND words!=archive_amounts(words)")
                try run("PRAGMA user_version=1")
                try run("COMMIT")
            } catch { try? run("ROLLBACK"); throw error }
        }
    }
    deinit { sqlite3_close(db) }

    private func string(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }
    private func run(_ sql: String, _ args: [String] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
        func failure() -> NSError {
            NSError(domain: "ArchiveSearch.SQLite", code: Int(sqlite3_errcode(db)),
                    userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (index, arg) in args.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index+1), arg, -1, transient) == SQLITE_OK else { throw failure() }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }
    private static let number = try! NSRegularExpression(pattern:#"[0-9]+(?:[ \t]*[,،٬٫.][ \t]*[0-9]+)+"#)
    private static let grouped = try! NSRegularExpression(pattern:#"^[0-9]{1,3}(?:[,،٬][0-9]{3})+(?:[.٫][0-9]+)?$"#)
    private static let dottedGroups = try! NSRegularExpression(pattern:#"^[0-9]{1,3}(?:\.[0-9]{3}){2,}(?:٫[0-9]+)?$"#)
    private static let decimal = try! NSRegularExpression(pattern:#"^[0-9]+(?:[.٫][0-9]+|[,،][0-9]{1,2})$"#)

    private static func amounts(_ text: String) -> String {
        let source = text as NSString
        let matches = number.matches(in:text,range:NSRange(location:0,length:source.length))
        guard !matches.isEmpty else { return text }
        let result = NSMutableString(string:text)
        for match in matches.reversed() {
            let value = source.substring(with:match.range).filter { !$0.isWhitespace }
            let range = NSRange(value.startIndex...,in:value)
            if grouped.firstMatch(in:value,range:range) != nil {
                result.replaceCharacters(in:match.range,with:value.filter { !",،٬".contains($0) }.replacingOccurrences(of:"٫",with:"."))
            } else if dottedGroups.firstMatch(in:value,range:range) != nil {
                result.replaceCharacters(in:match.range,with:value.replacingOccurrences(of:".",with:"").replacingOccurrences(of:"٫",with:"."))
            } else if decimal.firstMatch(in:value,range:range) != nil {
                result.replaceCharacters(in:match.range,with:value.map { ",،٫".contains($0) ? "." : String($0) }.joined())
            }
        }
        return result as String
    }

    static func fold(_ text: String) -> String {
        let plain = text.precomposedStringWithCompatibilityMapping.unicodeScalars.filter {
            $0.properties.generalCategory != .format && $0.properties.generalCategory != .nonspacingMark
        }
        return amounts(ArabicText.normalize(ArabicText.latinDigits(String(plain))))
    }
    func contains(_ id: UUID, digest: String) throws -> Bool {
        var exists = false
        try run("SELECT 1 FROM books WHERE id=? AND digest=?", [id.uuidString,digest]) { _ in exists = true }
        return exists
    }
    func replace(_ id: UUID, digest: String, pages: [String]) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try run("DELETE FROM pages WHERE id=?", [id.uuidString])
            for (i,text) in pages.enumerated() {
                try Task.checkCancellation()
                try run("INSERT INTO pages(id,n,body,words) VALUES(?,cast(? as integer),?,?)",
                        [id.uuidString,String(i+1),text,Self.fold(text)])
            }
            try run("INSERT OR REPLACE INTO books VALUES(?,?)", [id.uuidString,digest])
            try run("COMMIT")
        } catch { try? run("ROLLBACK"); throw error }
    }
    func prune(keeping ids: Set<UUID>) throws {
        var stale: [String] = []
        try run("SELECT id FROM books") { row in
            let key = self.string(row,0)
            if let id = UUID(uuidString:key), !ids.contains(id) { stale.append(key) }
        }
        for key in stale {
            try run("BEGIN IMMEDIATE")
            do {
                try run("DELETE FROM pages WHERE id=?", [key])
                try run("DELETE FROM books WHERE id=?", [key])
                try run("COMMIT")
            } catch { try? run("ROLLBACK"); throw error }
        }
    }
    func search(_ query: String) throws -> [ArchivePageHit] {
        let term = Self.fold(query)
        guard !term.isEmpty else { return [] }
        let indexed = trigram && term.unicodeScalars.count >= 3
        let condition = indexed ? "words MATCH ?2" : "instr(words,?1)>0"
        let args = indexed ? [term,"\""+term.replacingOccurrences(of: "\"", with: "\"\"")+"\""] : [term]
        var hits: [ArchivePageHit] = []
        try run("SELECT pages.id,digest,n,substr(body,max(1,instr(words,?1)-25),length(?1)+64),substr(words,max(1,instr(words,?1)-25),length(?1)+64) FROM pages JOIN books USING(id) WHERE "+condition+" ORDER BY pages.id,n", args) { row in
            try Task.checkCancellation()
            if let book = UUID(uuidString:self.string(row,0)) {
                let window = self.string(row,3)
                let raw = window.components(separatedBy:.newlines).first(where:{ Self.fold($0).contains(term) }) ?? window
                let excerpt = Self.fold(raw).contains(term) ? raw : self.string(row,4)
                hits.append(.init(book:book,digest:self.string(row,1),page:Int(sqlite3_column_int(row,2)),snippet:excerpt))
            }
        }
        return hits
    }
}
