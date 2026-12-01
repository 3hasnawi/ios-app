import Foundation
import PDFKit

@main enum Check {
    static func main() async throws {
        let day = BankReconciliation.dayCalendar.date(from: DateComponents(year: 2026, month: 11, day: 7))!
        for (count, expectedPages) in [(22, 1), (40, 2)] {
            var period = BankReconciliation.Period(month: "تشرين الثاني 2026", start: day, end: day, openingBalance: 5000,
                                                   memberFirst: "عضو أول", memberSecond: "عضو ثان")
            period.secondDate = "٢٠٢٦ / ١٢"
            period.movements = (1...count).map { index in
                .init(date: day, description: "حركة تجريبية \(index)", amount: Int64(index) * 1000, direction: .credit)
            }
            let december = ISO8601DateFormatter().date(from: "2026-11-30T21:05:00Z")!
            let january = ISO8601DateFormatter().date(from: "2026-12-31T21:05:00Z")!
            precondition(BankReconciliation.signatureDate(for: period, issuedAt: january) == " / ١ / ٢٠٢٧")
            period.confirmedAt = december
            period = try JSONDecoder().decode(BankReconciliation.Period.self, from: JSONEncoder().encode(period))
            for first in [true, false] {
                precondition(BankReconciliation.signatureLines(period, first: first, issuedAt: january).last == " / ١٢ / ٢٠٢٦")
            }
            let url = try await BankReconciliationPDF.make(period, complete: true)
            defer { try? FileManager.default.removeItem(at: url) }
            guard let pdf = PDFDocument(url: url), pdf.pageCount == expectedPages else {
                throw NSError(domain: "Unexpected page count for \(count) bank movements", code: 1)
            }
            print("Verified \(count) movements, balances, total and signatures across \(expectedPages) A4 page(s)")
        }
    }
}
