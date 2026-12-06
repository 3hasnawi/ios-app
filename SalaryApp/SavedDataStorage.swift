import Foundation

nonisolated struct SavedDataStorage: Sendable {
    let database: Int64
    let tables: StorageTableUsage?
    let archive: Int64
    let refunds: Int64
    let preferences: Int64
    let caches: Int64
    let other: Int64
    var total: Int64 { database + archive + refunds + preferences + caches + other }

    init(databaseURL: URL, archiveURL: URL, refundsURL: URL? = nil,
         library: URL? = nil, documents: URL? = nil, measureTables: Bool = false) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        func path(_ url: URL) -> String { url.standardizedFileURL.path }
        func bytes(_ url: URL?, excluding excluded: Set<String> = []) throws -> Int64 {
            guard let url, !excluded.contains(path(url)) else { return 0 }
            try Task.checkCancellation()
            do {
                let info = try url.resourceValues(forKeys: keys)
                if info.isSymbolicLink == true { return 0 }
                if info.isDirectory == true {
                    let children = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
                    return try children.reduce(Int64(0)) { $0 + (try bytes($1, excluding: excluded)) }
                }
                guard info.isRegularFile == true else { return 0 }
                guard let length = info.fileSize else { throw CocoaError(.fileReadUnknown) }
                return Int64(length)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return 0
            }
        }

        let db = databaseURL.resolvingSymlinksInPath()
        let files = ["", "-wal", "-shm", "-journal"].map { URL(fileURLWithPath: db.path + $0) }
        let usage = measureTables ? try? StorageTableUsage.read(db) : nil
        try Task.checkCancellation()
        guard let mainLength = try db.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw CocoaError(.fileReadUnknown) }
        database = try files.dropFirst().reduce(Int64(mainLength)) { $0 + (try bytes($1)) }
        if let usage, usage.total <= database { tables = usage } else { tables = nil }

        let library = library?.resolvingSymlinksInPath()
        let archiveDir = archiveURL.resolvingSymlinksInPath()
        let refundDir = refundsURL?.resolvingSymlinksInPath()
        let preferenceDir = library?.appendingPathComponent("Preferences")
        let cacheDir = library?.appendingPathComponent("Caches")
        archive = try bytes(archiveDir)
        refunds = try bytes(refundDir)
        preferences = try bytes(preferenceDir)
        caches = try bytes(cacheDir)
        let classified = Set((files + [archiveDir, refundDir, preferenceDir, cacheDir].compactMap { $0 }).map(path))
        other = try bytes(library, excluding: classified) + bytes(documents?.resolvingSymlinksInPath(), excluding: classified)
    }
}
