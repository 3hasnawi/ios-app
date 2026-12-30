import Foundation
import SQLite3

/// نقطة رجوع محلية قبل الاسترجاع؛ تُعاد قبل فتح SwiftData بعد أي توقف غير مكتمل.
/// لا تتغير صيغة النسخة المصدّرة ولا يُحذف المصدر القديم عند فشل الاسترجاع.
nonisolated enum RestoreSafety {
    private struct Marker: Codable { let folder: String; let store: URL; let hadBooks: Bool; var hadRefunds: Bool? = nil; var switchedStore: Bool? = nil }
    static var root: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("RestoreRecovery", isDirectory: true) }
    static var pending: Bool { importPending || FileManager.default.fileExists(atPath: root.appendingPathComponent("active.json").path) }
    // The active store remains untouched while a whole batch is built in a private copy.
    // Until the journal is removed, cold launch must select the previous store and settings.
    static var importJournal: URL { root.appendingPathComponent("import.plist") }
    static var importPending: Bool { FileManager.default.fileExists(atPath: importJournal.path) }
    private static func writePreferences(_ values: [String: Any], keys: [String], defaults: UserDefaults, domain: String) throws {
        var next = defaults.persistentDomain(forName: domain) ?? [:]
        for key in keys { next[key] = values[key] }
        defaults.setPersistentDomain(next, forName: domain)
        guard defaults.synchronize() else { throw failure("تعذّر تثبيت بيانات الاستيراد.") }
        let saved = defaults.persistentDomain(forName: domain) ?? [:]
        for key in keys {
            guard (saved[key] as? NSObject)?.isEqual(values[key]) ?? (values[key] == nil)
            else { throw failure("تعذّر التحقق من حفظ بيانات الاستيراد.") }
        }
    }
    static func prepareImport(keys: [String], defaults: UserDefaults, domain: String) throws {
        guard !pending else { throw failure("توجد عملية غير مكتملة.") }
        let prior = defaults.persistentDomain(forName: domain) ?? [:]
        let state: [String: Any] = ["keys": keys, "prior": prior.filter { keys.contains($0.key) }]
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
            .write(to: importJournal, options: .atomic)
    }
    private static func undoImport(defaults: UserDefaults, domain: String) throws {
        guard let state = try PropertyListSerialization.propertyList(from: Data(contentsOf: importJournal), format: nil) as? [String: Any],
              let keys = state["keys"] as? [String], let prior = state["prior"] as? [String: Any]
        else { throw failure("تعذّرت قراءة نقطة رجوع الاستيراد.") }
        try writePreferences(prior, keys: keys, defaults: defaults, domain: domain)
        try FileManager.default.removeItem(at: importJournal)
    }
    static func publishImport(_ updates: [String: Any], defaults: UserDefaults, domain: String) throws {
        let keys = Array(updates.keys)
        try prepareImport(keys: keys, defaults: defaults, domain: domain)
        do {
            try writePreferences(updates, keys: keys, defaults: defaults, domain: domain)
            try FileManager.default.removeItem(at: importJournal)
        } catch {
            try undoImport(defaults: defaults, domain: domain)
            throw error
        }
    }

    // A persistent read connection detects writes to the source while staging, including WAL commits.
    final class ImportSource {
        private let db: OpaquePointer
        private let initial: Int64
        init(_ url: URL) throws {
            var handle: OpaquePointer?
            guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle else {
                if let handle { sqlite3_close(handle) }
                throw failure("تعذّر فتح قاعدة الاستيراد.")
            }
            do { initial = try Self.version(handle) }
            catch { sqlite3_close(handle); throw error }
            db = handle
        }
        deinit { sqlite3_close(db) }
        private static func version(_ db: OpaquePointer) throws -> Int64 {
            var query: OpaquePointer?
            defer { sqlite3_finalize(query) }
            guard sqlite3_prepare_v2(db, "PRAGMA data_version", -1, &query, nil) == SQLITE_OK,
                  sqlite3_step(query) == SQLITE_ROW else { throw failure("تعذّر التحقق من قاعدة الاستيراد.") }
            return sqlite3_column_int64(query, 0)
        }
        func check() throws {
            guard try Self.version(db) == initial else { throw failure("تغيّرت البيانات أثناء الاستيراد. أعد المحاولة.") }
        }
    }

    static func prepare(store: URL, includeRefunds: Bool = false, defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) throws {
        guard !pending else { throw failure("يوجد استرجاع غير مكتمل؛ أغلق التطبيق وافتحه لإعادة البيانات السابقة.") }
        let fm = FileManager.default
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var activated = false
        defer { if !activated { try? fm.removeItem(at: folder) } }
        try snapshot(from: store, to: folder.appendingPathComponent("database.sqlite"))
        let books = OfficialBookFiles.root
        let hadBooks = fm.fileExists(atPath: books.path)
        if hadBooks { try fm.copyItem(at: books, to: folder.appendingPathComponent("books")) }
        var hadRefunds: Bool?
        if includeRefunds {
            try RefundBackup.lock.withLock {
                let refunds = RefundStorage.local.root
                hadRefunds = fm.fileExists(atPath: refunds.path)
                if hadRefunds == true { try fm.copyItem(at: refunds, to: folder.appendingPathComponent("refunds")) }
            }
        }
        let settings = domain.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0).write(to: folder.appendingPathComponent("defaults.plist"), options: .atomic)
        let marker = Marker(folder: folder.lastPathComponent, store: store, hadBooks: hadBooks, hadRefunds: hadRefunds)
        try JSONEncoder().encode(marker).write(to: root.appendingPathComponent("active.json"), options: .atomic)
        activated = true
    }
    // تبقى قاعدة SQLite القديمة في مكانها. ننقل المجلدات على نفس القرص بعد تثبيت سجل التراجع.
    static func prepareSwitch(store: URL, includeRefunds: Bool, defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) throws {
        guard !pending else { throw failure("يوجد استرجاع غير مكتمل.") }
        let fm = FileManager.default
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let settings = domain.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0)
            .write(to: folder.appendingPathComponent("defaults.plist"), options: .atomic)
        let books = OfficialBookFiles.root, refunds = RefundStorage.local.root
        try RefundBackup.lock.withLock {
            let marker = Marker(folder: folder.lastPathComponent, store: store, hadBooks: fm.fileExists(atPath: books.path),
                                hadRefunds: includeRefunds ? fm.fileExists(atPath: refunds.path) : nil, switchedStore: true)
            try JSONEncoder().encode(marker).write(to: root.appendingPathComponent("active.json"), options: .atomic)
            if marker.hadBooks { try fm.moveItem(at: books, to: folder.appendingPathComponent("books")) }
            if marker.hadRefunds == true { try fm.moveItem(at: refunds, to: folder.appendingPathComponent("refunds")) }
        }
    }

    private static func failure(_ text: String) -> NSError { NSError(domain: "RestoreSafety", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
    /// SQLite online backup يشمل سجلات WAL الملتزمة، بخلاف نسخ ملف القاعدة المفتوحة مباشرة.
    static func snapshot(from source: URL, to destination: URL) throws {
        var input: OpaquePointer?, output: OpaquePointer?
        guard sqlite3_open_v2(source.path, &input, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let input { sqlite3_close(input) }; throw failure("تعذّر فتح قاعدة البيانات لحفظ نقطة الرجوع.")
        }
        defer { sqlite3_close(input) }
        guard sqlite3_open_v2(destination.path, &output, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            if let output { sqlite3_close(output) }; throw failure("تعذّر إنشاء نقطة الرجوع؛ تحقق من مساحة الجهاز.")
        }
        defer { sqlite3_close(output) }
        guard let backup = sqlite3_backup_init(output, "main", input, "main") else { throw failure("تعذّر تجهيز نقطة الرجوع.") }
        let result = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE, finish == SQLITE_OK else { throw failure("تعذّر إكمال نقطة الرجوع (\(result)/\(finish))؛ بقيت البيانات دون استبدال.") }
        // ملف اللقطة مستقل: لا يعتمد على ملفات WAL/SHM مؤقتة قد تُحذف بعد إغلاق الاتصال.
        guard sqlite3_exec(output, "PRAGMA journal_mode=DELETE", nil, nil, nil) == SQLITE_OK else {
            throw failure("تعذّر تثبيت ملف نقطة الرجوع.")
        }
    }
    /// يُستدعى عند البدء فقط، قبل فتح أي ModelContainer للقاعدة.
    static func recoverIfNeeded(defaults preferences: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) throws {
        if importPending {
            guard let domain else { throw failure("تعذّر تحديد مكان حفظ الاستيراد.") }
            try undoImport(defaults: preferences, domain: domain)
        }
        guard pending else { try discardInactive(); return }
        let fm = FileManager.default
        let marker = try JSONDecoder().decode(Marker.self, from: Data(contentsOf: root.appendingPathComponent("active.json")))
        guard UUID(uuidString: marker.folder) != nil else { throw failure("نقطة الرجوع غير صالحة؛ لم تُحذف الملفات.") }
        let folder = root.appendingPathComponent(marker.folder, isDirectory: true)
        guard let defaults = try PropertyListSerialization.propertyList(from: Data(contentsOf: folder.appendingPathComponent("defaults.plist")), format: nil) as? [String: Any] else { throw failure("إعدادات نقطة الرجوع غير صالحة.") }
        if marker.switchedStore != true {
            let ready = folder.appendingPathComponent("ready.sqlite")
            if fm.fileExists(atPath: ready.path) { try fm.removeItem(at: ready) }
            try snapshot(from: folder.appendingPathComponent("database.sqlite"), to: ready)
            // لا توجد اتصالات مفتوحة هنا. إعادة المحاولة من نفس اللقطة آمنة عند توقف العملية.
            if fm.fileExists(atPath: marker.store.path) { _ = try fm.replaceItemAt(marker.store, withItemAt: ready) }
            else { try fm.moveItem(at: ready, to: marker.store) }
            for suffix in ["-wal", "-shm"] {
                let sidecar = URL(fileURLWithPath: marker.store.path + suffix)
                if fm.fileExists(atPath: sidecar.path) { try fm.removeItem(at: sidecar) }
            }
        }
        func recoverDirectory(_ name: String, _ destination: URL, existed: Bool) throws {
            let original = folder.appendingPathComponent(name)
            // الانقطاع بعد تسجيل العلامة وقبل نقل الأصل لا يستدعي استبداله.
            if marker.switchedStore == true && existed && !fm.fileExists(atPath: original.path) { return }
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            if existed { try fm.copyItem(at: original, to: destination) }
        }
        try recoverDirectory("books", OfficialBookFiles.root, existed: marker.hadBooks)
        if let hadRefunds = marker.hadRefunds { try recoverDirectory("refunds", RefundStorage.local.root, existed: hadRefunds) }
        // نستبدل مفاتيح مجال التطبيق فقط؛ لا نمس افتراضيات النظام.
        if let domain { preferences.setPersistentDomain(defaults, forName: domain) }
        preferences.synchronize()
        try finish()
    }
    private static func discardInactive() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return }
        for folder in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where UUID(uuidString: folder.lastPathComponent) != nil {
            try fm.removeItem(at: folder)
        }
    }
    static func finish() throws {
        let fm = FileManager.default
        let markerURL = root.appendingPathComponent("active.json")
        guard fm.fileExists(atPath: markerURL.path) else { return }
        let marker = try JSONDecoder().decode(Marker.self, from: Data(contentsOf: markerURL))
        try fm.removeItem(at: markerURL)
        guard UUID(uuidString: marker.folder) != nil else { return }
        let obsolete = root.appendingPathComponent(marker.folder)
        if marker.switchedStore == true {
            // حذف ملفات الأرشيف السابق قد يستغرق وقتاً بعد اكتمال التبديل.
            DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: obsolete) }
        } else { try? fm.removeItem(at: obsolete) }
    }
}
