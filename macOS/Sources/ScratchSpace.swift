import Foundation
import Darwin

/// A private working directory, never a transfer, restore or user-selected destination.
/// The parent and MacLedger each hold a shared lock until their last use.
final class ScratchSpace: Sendable {
    enum Kind: String, Codable { case ledger, printPDF }
    private struct Owner: Codable {
        let id: UUID
        let kind: Kind
        let revision: UUID?
    }
    private static let prefix = "Mahasibi-work-v1-"
    private static let marker = ".owner-v1"
    private let lease: FileHandle
    private let owner: Owner
    let root: URL
    var url: URL { root.appendingPathComponent("backup.zip") }

    init(_ kind: Kind, revision: UUID? = nil, parent: URL = FileManager.default.temporaryDirectory) throws {
        let record = Owner(id: UUID(), kind: kind, revision: revision)
        let directory = parent.appendingPathComponent(Self.prefix + record.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let marker = directory.appendingPathComponent(Self.marker)
        let fd = open(marker.path, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_SHLOCK, 0o600)
        guard fd >= 0 else {
            _ = rmdir(directory.path)
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: JSONEncoder().encode(record))
        } catch {
            _ = unlink(marker.path)
            _ = rmdir(directory.path)
            throw error
        }
        root = directory
        owner = record
        lease = handle
    }

    deinit {
        // The owning operation has finished, including consumption of its staged output.
        // If a helper still holds the lease, defer cleanup to a later launch.
        let fd = lease.fileDescriptor
        if flock(fd, LOCK_EX | LOCK_NB) == 0, Self.matches(fd, in: root) {
            Self.clean(root, owner: owner, abandoned: false, original: nil)
        }
        try? lease.close()
    }

    private static func attributes(_ file: URL, _ type: mode_t) -> stat? {
        var st = stat()
        guard lstat(file.path, &st) == 0, st.st_uid == geteuid(), st.st_mode & S_IFMT == type else { return nil }
        return st
    }

    private static func matches(_ fd: Int32, in directory: URL) -> Bool {
        var opened = stat()
        guard fstat(fd, &opened) == 0, opened.st_nlink == 1,
              let current = attributes(directory.appendingPathComponent(marker), S_IFREG) else { return false }
        return current.st_dev == opened.st_dev && current.st_ino == opened.st_ino
    }

    static func recover(in parent: URL, original: (UUID?) -> URL?) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            let directory = parent.appendingPathComponent(name, isDirectory: true)
            guard let folder = attributes(directory, S_IFDIR), folder.st_mode & 0o077 == 0 else { continue }
            let path = directory.appendingPathComponent(marker)
            guard let info = attributes(path, S_IFREG), info.st_size > 0, info.st_size <= 512 else { continue }
            let fd = open(path.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_EXLOCK)
            guard fd >= 0 else { continue }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            guard matches(fd, in: directory), let bytes = try? handle.read(upToCount: 513),
                  let owner = try? JSONDecoder().decode(Owner.self, from: bytes),
                  name == prefix + owner.id.uuidString else { continue }
            clean(directory, owner: owner, abandoned: true, original: original(owner.revision))
        }
    }

    private static func clean(_ directory: URL, owner: Owner, abandoned: Bool, original: URL?) {
        let fm = FileManager.default
        // Never follow links or recursively remove a directory. Unknown files survive
        // even inside a recognized work area. Only rmdir can remove an empty folder.
        func remove(_ file: URL, archive: Bool = false) {
            guard let info = attributes(file, S_IFREG) else { return }
            if abandoned {
                guard info.st_nlink == 1 else { return }
                if archive {
                    guard let original, let source = attributes(original, S_IFREG),
                          source.st_size > 0, source.st_size == info.st_size,
                          source.st_dev != info.st_dev || source.st_ino != info.st_ino,
                          fm.contentsEqual(atPath: original.path, andPath: file.path) else { return }
                }
            }
            _ = unlink(file.path)
        }
        func names(_ folder: URL) -> [String] {
            (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        }
        if owner.kind == .printPDF {
            remove(directory.appendingPathComponent("statement.pdf"))
        } else {
            let scratch = directory.appendingPathComponent("scratch")
            if attributes(scratch, S_IFDIR) != nil {
                for name in names(scratch) where name.count == 32 && name.allSatisfy(\.isHexDigit) {
                    let stage = scratch.appendingPathComponent(name)
                    guard attributes(stage, S_IFDIR) != nil else { continue }
                    for item in ["lookup.db","lookup.db-wal","lookup.db-shm","lookup.db-journal"] {
                        remove(stage.appendingPathComponent(item))
                    }
                    let zip = stage.appendingPathComponent("نسخة الرواتب.zip")
                    remove(zip, archive: true)
                    if !fm.fileExists(atPath: zip.path) {
                        for item in ["archive.sha256","supporting-hashes.json","backup-imported-at.json"] {
                            remove(stage.appendingPathComponent(item))
                        }
                    }
                    _ = rmdir(stage.path)
                }
                for name in ["import.lock","device-preferences.json"] {
                    remove(scratch.appendingPathComponent(name))
                }
                if names(scratch) == ["current"] { remove(scratch.appendingPathComponent("current")) }
                _ = rmdir(scratch.path)
            }
            for name in ["base.zip","backup.zip"] {
                let zip = directory.appendingPathComponent(name)
                remove(zip, archive: true)
                if !fm.fileExists(atPath: zip.path) {
                    remove(zip.appendingPathExtension("hashes"))
                    remove(zip.appendingPathExtension("sha256"))
                }
            }
            for name in ["report-session","request.json","result.json","letter.pdf","report.pdf","report.html",
                         "report.xlsx","out.pdf","out.html","out.xlsx","out.csv"] {
                remove(directory.appendingPathComponent(name))
            }
            // Inputs, exports and review files are only disposable during a normal
            // hand-off. An interrupted import may contain a unique archive.
            if !abandoned {
                for name in names(directory) where name == "out.zip" ||
                    name.range(of: #"^(input\.(pdf|xlsx|xls|csv|mdb|accdb|zip)|batch-[0-9]+\.(xlsx|xls|csv|mdb|accdb|zip)|[0-9]+\.csv)$"#, options: .regularExpression) != nil {
                    remove(directory.appendingPathComponent(name))
                }
            }
        }
        if names(directory) == [marker] {
            _ = unlink(directory.appendingPathComponent(marker).path)
            _ = rmdir(directory.path)
        }
    }
}
