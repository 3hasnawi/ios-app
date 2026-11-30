import Foundation
import PDFKit
import CryptoKit
import libtesseract

nonisolated enum ArchivePageReader {
    private final class Reader {
        private let engine: OpaquePointer
        init() throws {
            guard let path = Bundle.main.url(forResource: "ara", withExtension: "traineddata", subdirectory: "tessdata"),
                  let handle = TessBaseAPICreate() else { throw CocoaError(.fileReadNoSuchFile) }
            guard TessBaseAPIInit3(handle, path.deletingLastPathComponent().path, "ara+eng") == 0 else {
                TessBaseAPIDelete(handle)
                throw CocoaError(.fileReadCorruptFile)
            }
            engine = handle
        }
        deinit { TessBaseAPIDelete(engine) }
        func read(_ page: CGPDFPage) throws -> String {
            let box = page.getBoxRect(.cropBox)
            let rotated = page.rotationAngle % 180 != 0
            let w = rotated ? box.height : box.width, h = rotated ? box.width : box.height
            guard w.isFinite, h.isFinite, w > 0, h > 0 else { throw OfficialBookError.damagedPDF }
            let width = max(1,Int((2400*(w/max(w,h))).rounded())), height = max(1,Int((2400*(h/max(w,h))).rounded()))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let bytes = context.data else { throw CocoaError(.fileReadUnknown) }
            let bounds = CGRect(x:0,y:0,width:width,height:height)
            context.setFillColor(gray:1,alpha:1)
            context.fill(bounds)
            context.concatenate(page.getDrawingTransform(.cropBox, rect:bounds, rotate:0, preserveAspectRatio:true))
            context.drawPDFPage(page)
            return try withExtendedLifetime(context) {
                TessBaseAPISetImage(engine, bytes.assumingMemoryBound(to:UInt8.self), Int32(width), Int32(height), 1, Int32(width))
                TessBaseAPISetSourceResolution(engine, 300)
                defer { TessBaseAPIClear(engine) }
                guard let result = TessBaseAPIGetUTF8Text(engine) else { throw CocoaError(.fileReadCorruptFile) }
                defer { TessDeleteText(result) }
                return String(cString: result)
            }
        }
    }

    private static func hasPageImage(_ page: CGPDFPage) -> Bool {
        // الموارد قد تكون موروثة من عقدة Pages بدلاً من قاموس الصفحة.
        var node = page.dictionary
        for _ in 0..<32 {
            guard let dictionary = node else { break }
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(dictionary,"Resources",&resources), let resources {
                var objects: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(resources,"XObject",&objects), let objects else { return false }
                var found = false
                CGPDFDictionaryApplyFunction(objects,{ _, object, context in
                    var stream: CGPDFStreamRef?
                    guard let context, CGPDFObjectGetValue(object,.stream,&stream), let stream,
                          let info = CGPDFStreamGetDictionary(stream) else { return }
                    var subtype: UnsafePointer<CChar>?
                    guard CGPDFDictionaryGetName(info,"Subtype",&subtype), let subtype else { return }
                    var width: CGPDFInteger = 0, height: CGPDFInteger = 0
                    if String(cString:subtype) == "Form" ||
                        (CGPDFDictionaryGetInteger(info,"Width",&width) && CGPDFDictionaryGetInteger(info,"Height",&height) && max(width,height)>=600) {
                        context.assumingMemoryBound(to:Bool.self).pointee = true
                    }
                }, &found)
                return found
            }
            var parent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(dictionary,"Parent",&parent) else { break }
            node = parent
        }
        return false
    }

    private static func searchablePDFText(_ text: String) -> String {
        let alternatives = text.components(separatedBy:.newlines).compactMap { line -> String? in
            guard line.unicodeScalars.contains(where:{ (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFC).contains($0.value) }) else { return nil }
            var result = "", latin = ""
            for char in line.precomposedStringWithCompatibilityMapping.reversed() {
                if char.isNumber || (char.isASCII && char.isLetter) { latin.append(char) }
                else { result += String(latin.reversed()); latin = ""; result.append(char) }
            }
            return result + String(latin.reversed())
        }
        return (alternatives + [text]).joined(separator:"\n")
    }

    static func prepare(_ book: OfficialBook, index: ArchivePageIndex, directory: URL = OfficialBookFiles.root, progress: (Int,Int) async -> Void) async throws -> String {
        let bytes = try Data(contentsOf:OfficialBookFiles.file(book.id,in:directory),options:.mappedIfSafe)
        let digest = SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
        if try index.contains(book.id,digest:digest) { return digest }
        guard let document = PDFDocument(data:bytes), document.pageCount==book.pages else { throw OfficialBookError.damagedPDF }
        var engine: Reader?
        var pages: [String] = []
        for i in 0..<document.pageCount {
            try Task.checkCancellation()
            await progress(i+1,document.pageCount)
            let text = try autoreleasepool {
                guard let page = document.page(at:i), let reference = page.pageRef else { throw OfficialBookError.damagedPDF }
                let body = (page.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                guard body.isEmpty || hasPageImage(reference) else { return body }
                if engine == nil { engine = try Reader() }
                let scanned = try engine!.read(reference)
                return [body,scanned].filter { !$0.isEmpty }.joined(separator:"\n")
            }
            pages.append(searchablePDFText(text))
        }
        try Task.checkCancellation()
        try index.replace(book.id,digest:digest,pages:pages)
        return digest
    }
    #if targetEnvironment(simulator)
    static func checkFixture(_ url: URL) async throws -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let index = try ArchivePageIndex(directory:folder)
        let book = OfficialBook(id:UUID(),title:"Scan 001",month:"2026",pages:2,createdAt:.now)
        try FileManager.default.copyItem(at:url,to:OfficialBookFiles.file(book.id,in:folder))
        let digest = try await prepare(book,index:index,directory:folder) { _,_ in }
        for (word,n) in [("المخصصات",1),("٤٨١٦",1),("المصارف",2),("٩٣٧٥",2)] {
            guard try index.search(word).contains(where:{ $0.book == book.id && $0.digest == digest && $0.page == n }) else { return false }
        }
        return true
    }
    #endif

}
