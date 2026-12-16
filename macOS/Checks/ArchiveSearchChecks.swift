import Foundation
import PDFKit

// Compile alongside the archive service and its dependencies, without the app entry point.
@main enum ArchiveSearchChecks {
    static func main() async throws {
        let book=ArchivedDocument(id:UUID(),title:"سجل",month:"شباط",pages:3,entity:"اختبار",number:"١٢٣")
        let pages=[book.id:[
            0:ArchiveText("سالم حسن\nعلي حسين الجنابي\nأَحْمَد حامد الكيلاني\n123\n456"),
            1:ArchiveText("أحمد أحمد الكيلاني\nمديرية تنفيذ المدينة"),
            2:ArchiveText(ArchivePageText(text:"الجهة",alternatives:"مديرية تنفيذ المدائن"))
        ]]
        func find(_ query:String)->[Int] {
            ArchiveHit.search([book],pages,query,"","").first?.matches ?? []
        }
        precondition(find("علي سالم الجنابي").isEmpty)
        precondition(find("علي حسين الجنابي")==[0])
        precondition(find("احمد أحمد الكيلاني")==[1])
        precondition(find("123456").isEmpty)
        precondition(find("المدائن")==[2] && find("المداين")==[2])
        precondition(find("المدينة")==[1] && find("123 المدائن")==[2])
        precondition(pages[book.id]?[2]?.text=="الجهة")
        precondition(ArchiveHit.search([book],pages,"المدائن","آذار","").isEmpty)
        let weak=ArchiveText(ArchivePageText(text:"سجل الدفعات",alternatives:"مديرية تنفيذ الهندية"))
        precondition(weak.matches(.init(ArchiveText.terms(" الهندية "))))
        precondition(weak.matches(.init(ArchiveText.terms("الهنديه"))))
        precondition(!weak.matches(.init(ArchiveText.terms("الهندسة"))))
        precondition(weak.text=="سجل الدفعات")
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let ocr=ArchiveOCR(directory:directory)
        let pdf=PDFDocument()
        for rotation in [0,90,270] {
            let page=PDFPage()
            page.setBounds(CGRect(x:0,y:0,width:420,height:600),for:.mediaBox)
            page.rotation=rotation
            pdf.insert(page,at:pdf.pageCount)
        }
        let data=pdf.dataRepresentation()!
        let failures=try await ocr.extract(book,data){_,page in precondition(page.text.isEmpty)}
        precondition(failures==0 && ocr.cached(book,data)?.count==3)
        precondition(ocr.cached(book,Data())==nil)
        print("PASS Arabic matching, alternatives, filters, rotated blank pages, cache and digest")
    }
}
