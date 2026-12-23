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

    // A non-searchable marker in the local cache only, never in the original PDF.
    static let possiblePrefix = "\u{2063}\u{2063}"

    static func fold(_ text: String) -> String {
        let plain = text.precomposedStringWithCompatibilityMapping.unicodeScalars.filter {
            $0.properties.generalCategory != .format && $0.properties.generalCategory != .nonspacingMark
        }
        let normalized = amounts(ArabicText.normalize(ArabicText.latinDigits(String(plain))))
        // احتفظ بالفاصلة العشرية حتى لا يتطابق المبلغ مع عدد أكبر بمئة مرة.
        var key = ""
        for i in normalized.indices {
            let char = normalized[i]
            if char.isLetter || char.isNumber {
                key.append(char)
            } else if char == ".", i != normalized.startIndex, normalized[normalized.index(before:i)].isNumber,
                      let next = normalized[normalized.index(after:i)...].first, next.isNumber {
                key.append(char)
            }
        }
        return key
    }

    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }.filter { !$0.isEmpty }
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
                        [id.uuidString,String(i+1),text,text.split(whereSeparator: \.isNewline).map { Self.fold(String($0)) }.joined(separator:"\n")])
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
    private struct Query {
        let terms:[Data]
        let sameRow:Bool
        let repeated:[(Data,Int)]
        init(_ words:[String]) {
            terms=words.map { Data($0.utf8) }
            sameRow=words.count>1 && words.allSatisfy { term in
                term.unicodeScalars.allSatisfy { (0x0600...0x06ff).contains($0.value) }
            }
            repeated=Dictionary(grouping:terms,by:{$0}).compactMap { key,values in
                values.count>1 ? (key,values.count):nil
            }
        }

        func matches(_ key:Data)->Bool {
            guard terms.allSatisfy({key.range(of:$0) != nil}) else{return false}
            guard sameRow else{return true}
            return key.split(separator:10).contains { line in
                guard terms.allSatisfy({line.range(of:$0) != nil}) else{return false}
                for (word,count) in repeated {
                    var start=line.startIndex
                    for _ in 0..<count {
                        guard let hit=line.range(of:word,in:start..<line.endIndex) else{return false}
                        start=hit.upperBound
                    }
                }
                return true
            }
        }
    }
    func search(_ query: String, metadata: [UUID:String] = [:]) throws -> [ArchivePageHit] {
        let terms = Self.terms(query)
        guard !terms.isEmpty else { return [] }
        // Prefilter candidates with SQLite, then enforce row and repetition rules.
        let keys = Set(terms)
        let indexed = trigram && keys.count <= 32 && keys.allSatisfy { $0.unicodeScalars.count >= 3 }
        let condition: String
        let args: [String]
        if indexed {
            condition = " WHERE words MATCH ?"
            args = [keys.map { "\"" + $0 + "\"" }.joined(separator:" OR ")]
        } else if keys.count <= 32 {
            condition = " WHERE " + keys.map { _ in "instr(words,?) > 0" }.joined(separator:" OR ")
            args = Array(keys)
        } else {
            condition = ""
            args = []
        }
        var hits: [ArchivePageHit] = []
        var lookups: [UUID:Query] = [:]
        try run("SELECT pages.id,digest,n,body,words FROM pages JOIN books USING(id)" + condition + " ORDER BY pages.id,n",args) { row in
            try Task.checkCancellation()
            guard let book = UUID(uuidString:self.string(row,0)) else { return }
            if lookups[book] == nil {
                let fields = metadata[book] ?? ""
                let needed = terms.filter { !fields.contains($0) }
                lookups[book] = Query(needed.isEmpty ? terms : needed)
            }
            guard let lookup = lookups[book], lookup.matches(Data(self.string(row,4).utf8)) else { return }
            var snippet = ""
            for line in self.string(row,3).split(whereSeparator: \.isNewline) {
                let key = Data(Self.fold(String(line)).utf8)
                if lookup.matches(key) { snippet = String(line); break }
                if snippet.isEmpty && lookup.terms.contains(where:{key.range(of:$0) != nil}) { snippet = String(line) }
            }
            if snippet.hasPrefix(Self.possiblePrefix) {
                snippet = "قراءة محتملة · " + String(snippet.dropFirst(Self.possiblePrefix.count))
            }
            hits.append(.init(book:book,digest:self.string(row,1),page:Int(sqlite3_column_int(row,2)),snippet:snippet))
        }
        return hits
    }
}
