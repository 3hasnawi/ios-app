import Foundation
import ZIPFoundation
import CryptoKit

extension LeavePayment {
    nonisolated static func entered(name: String, rank: String, amount: String, month: String, year: String, note: String) throws -> Self {
        guard let n = ArabicText.number(from: amount), n > 0, n.rounded() == n,
              let y = Int(ArabicText.latinDigits(year).trimmingCharacters(in: .whitespacesAndNewlines)) else { throw LeaveRegister.Failure.invalid }
        let whole = Int64(n)
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let row = Self(id: UUID().uuidString, name: clean(name), rank: clean(rank), amount: whole, month: clean(month), year: y, note: clean(note))
        try row.validate()
        return row
    }

    nonisolated static func workbook(_ url: URL) throws -> [Self] {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 32*1024*1024 else { throw CheckedArchive.Failure.tooLarge }
        let archive = try Archive(url: url, accessMode: .read)
        let index = try CheckedArchive.Index(archive)
        _ = try CheckedArchive.total(index.entries, limit: 128*1024*1024)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func extract(_ entry: Entry) throws -> URL {
            let file = dir.appendingPathComponent(UUID().uuidString)
            try CheckedArchive.write(entry, from: archive, to: file, limit: 128*1024*1024)
            return file
        }
        let strings = try index["xl/sharedStrings.xml"].map { try SharedStringsReader.read(extract($0)) } ?? []
        var rows: [Self] = [], copies: [String: Int] = [:]
        for sheet in index.entries where sheet.path.hasPrefix("xl/worksheets/") && sheet.path.hasSuffix(".xml") && !sheet.path.contains("_rels") {
            var columns: [Int]?; var failure: Error?; var number = 0
            try WorksheetReader.read(extract(sheet), sharedStrings: strings) { values in
                number += 1
                guard failure == nil else { return }
                guard let columns else {
                    let names = values.map { ArabicText.normalize($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    let found = ["الاسم","الرتبة","المبلغ","الشهر","السنة","الملاحظات"].map { names.firstIndex(of: ArabicText.normalize($0)) ?? -1 }
                    if [0,2,3,4].allSatisfy({ found[$0] >= 0 }) { columns = found }
                    return
                }
                let c = columns.map { values.indices.contains($0) ? values[$0].trimmingCharacters(in: .whitespacesAndNewlines) : "" }
                if c.allSatisfy(\.isEmpty) { return }
                do {
                    var row = try entered(name: c[0], rank: c[1], amount: c[2], month: c[3], year: c[4], note: c[5])
                    let fields = [row.name,row.rank,String(row.amount),row.month,String(row.year),row.note]
                    let key = fields.map { "\($0.utf8.count):\($0)" }.joined()
                    copies[key, default: 0] += 1
                    row.id = SHA256.hash(data: Data("\(key)#\(copies[key]!)".utf8)).map { String(format: "%02x", $0) }.joined()
                    guard rows.count < 100_000 else { throw CheckedArchive.Failure.tooLarge }
                    rows.append(row)
                } catch {
                    failure = NSError(domain: "LeaveWorkbook", code: 1, userInfo: [NSLocalizedDescriptionKey:
                        tr("صف \(number) · \(error.localizedDescription)", "Row \(number) · \(error.localizedDescription)")])
                }
            }
            if let failure { throw failure }
        }
        guard !rows.isEmpty else { throw NSError(domain: "LeaveWorkbook", code: 2, userInfo: [NSLocalizedDescriptionKey:
            tr("لم توجد دفعات تحت عناوين الاسم والمبلغ والشهر والسنة.", "No payments found under the name, amount, month and year headings.")]) }
        return rows
    }
}
