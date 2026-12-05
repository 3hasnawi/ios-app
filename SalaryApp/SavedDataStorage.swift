import Foundation

nonisolated struct SavedDataStorage: Sendable {
    let database: Int64
    let archive: Int64
    var total: Int64 { database + archive }

    init(databaseURL: URL, archiveURL: URL) throws {
        func size(of file: URL) throws -> Int64 {
            guard let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                throw CocoaError(.fileReadUnknown)
            }
            return Int64(bytes)
        }

        var measured = try size(of: databaseURL)
        for suffix in ["-wal", "-shm", "-journal"] {
            do { measured += try size(of: URL(fileURLWithPath: databaseURL.path + suffix)) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { continue }
        }
        database = measured
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: archiveURL, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            files = []
        }
        archive = try files.reduce(Int64(0)) { sum, file in
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return sum }
            return sum + (try size(of: file))
        }
    }
}
