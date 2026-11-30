import Foundation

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
        print("PASS Arabic phrase on native PDF and mixed text/image page")
    }
}
