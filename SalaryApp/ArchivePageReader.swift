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
            TessBaseAPISetPageSegMode(handle, PSM_AUTO)
            engine = handle
        }
        deinit { TessBaseAPIDelete(engine) }
        // احتفظ بسياق الصفحة لقراءة الأرقام، ولا تُرجع الكلمات المجاورة للتحديد.
        private func recognizedWords(in rect: CGRect) -> String? {
            guard TessBaseAPIRecognize(engine,nil) == 0,
                  let iterator = TessBaseAPIGetIterator(engine) else { return nil }
            defer { TessResultIteratorDelete(iterator) }
            guard let layout = TessResultIteratorGetPageIterator(iterator) else { return nil }
            var text = ""
            repeat {
                var left:Int32 = 0, top:Int32 = 0, right:Int32 = 0, bottom:Int32 = 0
                guard TessPageIteratorBoundingBox(layout,RIL_WORD,&left,&top,&right,&bottom) != 0 else { continue }
                let box = CGRect(x:Int(left),y:Int(top),width:Int(right-left),height:Int(bottom-top))
                let overlap = rect.intersection(box)
                guard !overlap.isEmpty, !box.isEmpty else { continue }
                let fraction = overlap.width*overlap.height / (box.width*box.height)
                guard fraction >= 0.1 else { continue }
                guard fraction >= 0.9 else { return nil }
                if let word = TessResultIteratorGetUTF8Text(iterator,RIL_WORD) {
                    defer { TessDeleteText(word) }
                    if !text.isEmpty { text += TessPageIteratorIsAtBeginningOf(layout,RIL_TEXTLINE) != 0 ? "\n" : " " }
                    text += String(cString:word)
                }
            } while TessResultIteratorNext(iterator,RIL_WORD) != 0
            return text.isEmpty ? nil : text
        }

        func read(_ page: CGPDFPage, region: CGRect? = nil) throws -> String {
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
            let transform = page.getDrawingTransform(.cropBox, rect:bounds, rotate:0, preserveAspectRatio:true)
            context.concatenate(transform)
            context.drawPDFPage(page)
            return try withExtendedLifetime(context) {
                TessBaseAPISetImage(engine, bytes.assumingMemoryBound(to:UInt8.self), Int32(width), Int32(height), 1, Int32(width))
                TessBaseAPISetSourceResolution(engine, 300)
                defer { TessBaseAPIClear(engine) }
                if let region {
                    let rect = region.applying(transform).integral.intersection(bounds)
                    guard !rect.isEmpty else { return "" }
                    let top = bounds.height-rect.maxY
                    if let words = recognizedWords(in:CGRect(x:rect.minX,y:top,width:rect.width,height:rect.height)) { return words }
                    TessBaseAPISetPageSegMode(engine,PSM_SINGLE_BLOCK)
                    TessBaseAPISetRectangle(engine,Int32(rect.minX),Int32(bounds.height-rect.maxY),Int32(rect.width),Int32(rect.height))
                }
                guard let result = TessBaseAPIGetUTF8Text(engine) else { throw CocoaError(.fileReadCorruptFile) }
                defer { TessDeleteText(result) }
                return String(cString: result)
            }
        }
    }

    static func selectedText(url: URL, page index: Int, region: CGRect) throws -> String {
        guard let document = PDFDocument(url:url), let page = document.page(at:index),
              let reference = page.pageRef else { throw OfficialBookError.damagedPDF }
        guard document.allowsCopying else { throw CocoaError(.fileReadNoPermission) }
        if let selection = page.selection(for:region), selection.bounds(for:page).intersects(region),
           let native = selection.string?.trimmingCharacters(in:.whitespacesAndNewlines),
           !native.isEmpty { return native }
        return try Reader().read(reference,region:region).trimmingCharacters(in:.whitespacesAndNewlines)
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
                    if ["Form", "Image"].contains(String(cString:subtype)) {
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

    // قد تعطي PDFKit حروفاً عربية عادية بترتيب الرسم من اليسار، حتى داخل كلمة واحدة.
    private static func needsArabicLayoutRead(_ page: PDFPage, text: String) -> Bool {
        var previous: CGRect?
        var offset = 0
        let count = page.numberOfCharacters
        for scalar in text.unicodeScalars {
            defer { offset += scalar.utf16.count }
            if scalar.properties.isWhitespace {
                if CharacterSet.newlines.contains(scalar) { previous = nil }
                continue
            }
            if scalar.properties.generalCategory == .format || scalar.properties.generalCategory == .nonspacingMark { continue }
            guard scalar.properties.generalCategory == .otherLetter,
                  (0x0600...0x08ff).contains(scalar.value) || (0xfb50...0xfdff).contains(scalar.value) || (0xfe70...0xfefc).contains(scalar.value)
            else { previous = nil; continue }
            guard offset < count else { return true }
            let rect = page.characterBounds(at:offset)
            guard !rect.isEmpty, !rect.isNull else { return true }
            if let previous, abs(rect.midY - previous.midY) < min(rect.height,previous.height) / 2,
               rect.midX > previous.midX + min(rect.width,previous.width) / 2 { return true }
            previous = rect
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
        let digest = "v2:" + SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
        if try index.contains(book.id,digest:digest) { return digest }
        guard let document = PDFDocument(data:bytes), document.pageCount==book.pages else { throw OfficialBookError.damagedPDF }
        var engine: Reader?
        var pages: [String] = []
        for i in 0..<document.pageCount {
            try Task.checkCancellation()
            await progress(i+1,document.pageCount)
            let text = try autoreleasepool {
                guard let page = document.page(at:i), let reference = page.pageRef else { throw OfficialBookError.damagedPDF }
                let native = page.string ?? ""
                let body = native.trimmingCharacters(in:.whitespacesAndNewlines)
                guard body.isEmpty || hasPageImage(reference) || needsArabicLayoutRead(page,text:native) else { return body }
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
    #if targetEnvironment(simulator) || os(macOS)
    static func checkFixture(_ url: URL) async throws -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let index = try ArchivePageIndex(directory:folder)
        let book = OfficialBook(id:UUID(),title:"Scan 001",month:"2026",pages:2,createdAt:.now)
        try FileManager.default.copyItem(at:url,to:OfficialBookFiles.file(book.id,in:folder))
        let oldDigest = SHA256.hash(data:try Data(contentsOf:url)).map { String(format:"%02x",$0) }.joined()
        try index.replace(book.id,digest:oldDigest,pages:["", "Archive 002"])
        let digest = try await prepare(book,index:index,directory:folder) { _,_ in }
        for (word,n) in [("المخصصات",1),("٤٨١٦",1),("المصارف",2),("٩٣٧٥",2),("ابي غريب",1),("ابي غريب",2),
                         ("2345678.90",1),("٢٬٣٤٥٬٦٧٨٫٩٠",1),("2.345.678٫90",1)] {
            guard try index.search(word).contains(where:{ $0.book == book.id && $0.digest == digest && $0.page == n }) else {
                print("Archive fixture missing page \(n) for \(word)")
                return false
            }
        }
        guard try index.search("234567890").isEmpty else { return false }
        // بيانات وهمية: تحديد الرقم وحده في صفحة نصية ثم رقم آخر داخل صورة.
        guard let document = PDFDocument(url:url), let page = document.page(at:0),
              let number = document.findString("4816",withOptions:[]).first,
              try selectedText(url:url,page:0,region:number.bounds(for:page)).contains("4816"),
              try selectedText(url:url,page:1,region:CGRect(x:214,y:682,width:65,height:29)) == "9375"
        else { return false }
        return true
    }
    #endif

}
