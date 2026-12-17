// Run from macOS with xcrun swift Checks/KashidaChecks.swift after rebuilding MacLedger.
// Manual synthetic letters only. No archive, user database or installed app.
import Foundation
import PDFKit

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:root) }
let paragraph = "نرجو التفضل بالاطلاع على تفاصيل المبالغ المبينة في الكشف المرفق وإجراء ما يلزم بشأن تسوية الحسابات المالية وإعلامنا بنتيجة التدقيق بعد مطابقة البيانات مع السجلات المعتمدة لدى قسم الحسابات وإرسال نسخة من إشعار التحويل إلى الجهة المعنية."
let body = paragraph + "\nيرجى اعتماد الرقم IQ00TEST000000000000000 والمبلغ ١٢٣٤٥٦٧ دينار فقط بعد التحقق من مطابقته مع تفاصيل الكتاب المرفق.\nمع التقدير."

func render(_ text:String, level:String? = nil, spacing:String = "medium", size:Int = 14) throws -> PDFDocument {
    var draft:[String:Any] = ["title":"تجربة","body":text,"bodyAlignment":"justified",
        "firstSigner":"اسم افتراضي","bodySpacing":spacing,"fontSizes":["body":size]]
    draft["bodyKashida"] = level
    let request:[String:Any] = ["operation":"letterLayout","kind":"custom","month":"تشرين الثاني 2026",
                               "action":"preview","template":draft]
    try JSONSerialization.data(withJSONObject:request).write(to:root.appendingPathComponent("request.json"))
    let task = Process()
    task.executableURL = URL(fileURLWithPath:"LedgerBuild/MacLedger")
    task.arguments = [root.path]
    try task.run()
    task.waitUntilExit()
    precondition(task.terminationStatus == 0)
    return PDFDocument(data:try Data(contentsOf:root.appendingPathComponent("letter.pdf")))!
}

func rows(_ pdf:PDFDocument) -> [(String,CGRect)] {
    let page = pdf.page(at:0)!
    let parts = page.selection(for:page.bounds(for:.mediaBox))!.selectionsByLine()
    let grouped = Dictionary(grouping:parts) { Int($0.bounds(for:page).midY.rounded()) }
    return grouped.sorted { $0.key > $1.key }.map { _, pieces in
        let ordered = pieces.sorted { $0.bounds(for:page).midX > $1.bounds(for:page).midX }
        return (ordered.compactMap(\.string).joined(),pieces.reduce(CGRect.null){ $0.union($1.bounds(for:page)) })
    }
}

let plain = try rows(render(body,level:"none"))
precondition(!plain.contains { $0.0.contains("ـ") })
for level in [nil,"low","medium","high"] as [String?] {
    let styled = try rows(render(body,level:level))
    precondition(styled.count == plain.count)
    var extended = 0
    for ((text,box),(old,original)) in zip(styled,plain) {
        precondition(text.replacingOccurrences(of:"ـ",with:"").precomposedStringWithCompatibilityMapping == old.precomposedStringWithCompatibilityMapping)
        precondition(abs(box.midY-original.midY) < 1)
        if text.contains("ـ") {
            precondition(abs(box.minX-38) < 2 && abs(box.maxX-557.3) < 2)
            extended += 1
        }
    }
    precondition(extended > 0)
}
let long = String(repeating:paragraph+" ",count:6)
let normal = try render(long)
let compact = try render(long,spacing:"compact")
precondition(normal.pageCount > 1 && compact.pageCount == 1)
print("PASS Arabic joins, margins, unchanged text, amounts, IBAN, paragraph endings and A4 fit")

// Shift+Return forces a justified last line even with no text after it.
// A hard return leaves the very same words at their natural width.
let short = "يرجى التفضل بالاطلاع وإجراء اللازم ومفاتحة الجهات المختصة"
let forced = try rows(render(short+"\n"+short+"\u{2028}مع التقدير.\n"+short+"\u{2028}",level:"none"))
let matches = forced.filter { $0.0.replacingOccurrences(of:"ـ",with:"")
    .precomposedStringWithCompatibilityMapping
    .replacingOccurrences(of:"ی",with:"ي").replacingOccurrences(of:"ھ",with:"ه") == short.replacingOccurrences(of:" ",with:"") }
precondition(matches.count == 3)
precondition(matches[0].1.minX > 100 && !matches[0].0.contains("ـ"))
for (text,box) in matches.dropFirst() {
    precondition(text.contains("ـ") && abs(box.minX-38) < 2 && abs(box.maxX-557.3) < 2)
}
print("PASS manual breaks in the middle and at the end of the body")
