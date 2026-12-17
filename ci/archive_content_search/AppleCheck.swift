import Foundation
import CryptoKit
import AppKit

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
        try await checkArabicRows()
        try await checkArabicRows(tilted:true)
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
        try index.replace(book.id,digest:"v4:" + hash,pages:["تحويل مبلغ","Attachment 2"])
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

    static func checkArabicRows(tilted:Bool = false) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let index = try ArchivePageIndex(directory:directory)
        let book = OfficialBook(id:UUID(),title:"123",month:"2026",pages:1,createdAt:.now)
        let url = OfficialBookFiles.file(book.id,in:directory)
        var bounds = CGRect(x:0,y:0,width:600,height:800)
        guard let pdf = CGContext(url as CFURL,mediaBox:&bounds,nil),
              let image = CGContext(data:nil,width:1200,height:1600,bitsPerComponent:8,bytesPerRow:0,
                                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw OfficialBookError.damagedPDF }
        image.setFillColor(gray:1,alpha:1)
        image.fill(CGRect(x:0,y:0,width:1200,height:1600))
        if tilted {
            image.translateBy(x:20,y:0)
            image.rotate(by:0.018)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:image,flipped:false)
        for (n,word) in ["جهة التنفيذ","مديرية تنفيذ الهندية","مديرية تنفيذ المدائن"].enumerated() {
            let y = 1200 - 120*n
            image.stroke(CGRect(x:80,y:y,width:1040,height:120),width:3)
            image.stroke(CGRect(x:80,y:y,width:200,height:120),width:3)
            (word as NSString).draw(at:NSPoint(x:420,y:y+30),withAttributes:[
                .font:NSFont.systemFont(ofSize:48),.foregroundColor:tilted ? NSColor.darkGray : NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let scan = image.makeImage() else { throw OfficialBookError.damagedPDF }
        pdf.beginPDFPage(nil)
        pdf.draw(scan,in:bounds)
        pdf.endPDFPage()
        pdf.closePDF()
        _ = try await ArchivePageReader.prepare(book,index:index,directory:directory) { _,_ in }
        for word in ["الهندية"," الهنديه ","المدائن","المداين","١٢٣ الهندية"] {
            let hits = try index.search(word,metadata:[book.id:"123"])
            guard hits.count == 1, hits.first?.page == 1 else {
                print("Missing scanned word: \(word)")
                throw OfficialBookError.damagedPDF
            }
        }
        try index.replace(book.id,digest:"test",pages:["علي حسين الجنابي 123\nعمر سالم 456\nأحمد أحمد الكيلاني"])
        for word in ["علي سالم","علي علي","123456"] {
            guard try index.search(word).isEmpty else { throw OfficialBookError.damagedPDF }
        }
        for word in ["علي الجنابي","احمد أحمد","علي","عـلِيّ"] {
            guard try index.search(word).count == 1 else { throw OfficialBookError.damagedPDF }
        }
    }
}
