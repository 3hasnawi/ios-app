import Foundation
import Darwin

/// Publish on the destination volume. Keep the displaced file until the ledger commits.
enum PreparedExport {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    private struct File: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanos: Int

        static func read(_ url: URL) throws -> File? {
            var s = stat()
            if lstat(url.path, &s) != 0 {
                if errno == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard (s.st_mode & S_IFMT) == S_IFREG else { throw Failure("اختر ملفاً عادياً للحفظ.") }
            return File(device:s.st_dev, inode:s.st_ino, size:s.st_size,
                        seconds:s.st_mtimespec.tv_sec, nanos:s.st_mtimespec.tv_nsec)
        }
    }
    private static func move(_ from: URL, _ to: URL, swap: Bool) throws {
        guard renamex_np(from.path, to.path, UInt32(swap ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
    static func save<T>(_ data: Data, to url: URL, register: () throws -> T) throws -> T {
        try Task.checkCancellation()
        guard !data.isEmpty else { throw Failure("ملف التصدير فارغ.") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let previous = try File.read(url)
        var lockFD: Int32 = -1
        defer { if lockFD >= 0 { close(lockFD) } }
        if previous != nil {
            lockFD = open(url.path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_EXLOCK)
            guard lockFD >= 0 else { throw Failure("الملف مقفل أو غير قابل للكتابة.") }
        }
        let folder = try fm.url(for:.itemReplacementDirectory, in:.userDomainMask, appropriateFor:url, create:true)
        var cleanup = true
        defer { if cleanup { try? fm.removeItem(at:folder) } }
        let staged = folder.appendingPathComponent(url.lastPathComponent)
        try data.write(to:staged, options:.withoutOverwriting)
        guard let generated = try File.read(staged), try Data(contentsOf:staged) == data,
              try File.read(url) == previous else { throw Failure("تعذّر التحقق من الملف قبل الحفظ.") }
        try Task.checkCancellation()
        try move(staged, url, swap:previous != nil)
        do {
            guard try File.read(url) == generated, try File.read(staged) == previous,
                  try Data(contentsOf:url) == data else { throw Failure("تغيّر الملف أثناء الحفظ.") }
            try Task.checkCancellation()
            return try register()
        } catch let cause {
            do {
                guard try File.read(url) == generated, try File.read(staged) == previous,
                      try Data(contentsOf:url) == data else { throw Failure("تغيّر الملف.") }
                try move(url, staged, swap:previous != nil)
                // Do not discard a file substituted in the interval between the check and rename.
                guard try File.read(staged) == generated, try Data(contentsOf:staged) == data else {
                    throw Failure("تغيّر الملف أثناء التراجع.")
                }
            } catch {
                cleanup = false
                let path = fm.fileExists(atPath:staged.path) ? " الملف المحفوظ للمراجعة في "+staged.path : ""
                throw Failure("لم يُسجّل التجهيز وتعذّر التراجع. راجع "+url.path+" قبل إعادة التصدير."+path)
            }
            throw cause
        }
    }
}
