import Foundation
import CryptoKit

// بدائل لمجلد التطبيق وبيانات الكتاب فقط؛ قارئ PDF ومحرك الصور والفهرس من التطبيق.
struct OfficialBook {
    let id: UUID
    let title: String
    let month: String
    let pages: Int
    let createdAt: Date
}
enum OfficialBookFiles {
    static let root = FileManager.default.temporaryDirectory
    static func file(_ id: UUID, in directory: URL) -> URL { directory.appendingPathComponent(id.uuidString + ".pdf") }
}
enum OfficialBookError: Error { case damagedPDF }
enum AppSettings { static let locale = Locale(identifier:"ar_IQ") }

@main struct AppleCheck {
    static func main() async throws {
        let fixture = URL(fileURLWithPath:CommandLine.arguments[1])
        guard try await ArchivePageReader.checkFixture(fixture) else { throw OfficialBookError.damagedPDF }
        try await checkTransferTable(fixture.deletingLastPathComponent().appendingPathComponent("transfer-table.pdf"))
        try await checkTransferTable(fixture.deletingLastPathComponent().appendingPathComponent("light-table.pdf"), lightRules:true)
        print("PASS Arabic search on native, scanned and attached table pages")
    }

    static func checkTransferTable(_ fixture: URL, lightRules: Bool = false) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let book = OfficialBook(id:UUID(),title:"Fixture",month:"2026",pages:2,createdAt:.now)
        try FileManager.default.copyItem(at:fixture,to:OfficialBookFiles.file(book.id,in:directory))
        let index = try ArchivePageIndex(directory:directory)
        let hash = SHA256.hash(data:try Data(contentsOf:fixture)).map { String(format:"%02x",$0) }.joined()
        try index.replace(book.id,digest:"v3:" + hash,pages:["تحويل مبلغ","Attachment 2"])
        let digest = try await ArchivePageReader.prepare(book,index:index,directory:directory) { _,_ in }
        var expected = [("تحويل مبلغ",1),("مديرية تنفيذ المدائن",2)]
        if lightRules { expected.append(("جهة التنفيذ",2)) }
        for (phrase, page) in expected {
            let hits = try index.search(phrase)
            guard hits.count == 1, let hit = hits.first, hit.book == book.id, hit.page == page, hit.digest == digest else {
                print("Missing transfer fixture phrase on page \(page): \(phrase)")
                throw OfficialBookError.damagedPDF
            }
        }
        var reread = false
        _ = try await ArchivePageReader.prepare(book,index:index,directory:directory) { _,_ in reread = true }
        guard !reread, try index.search("مديرية تنفيذ الفلوجة").isEmpty else { throw OfficialBookError.damagedPDF }
    }
}
