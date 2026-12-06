import Foundation
import ZIPFoundation

extension AccountZeroForm {
    static func readWorkbook(_ url: URL) throws -> Self {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 100 * 1024 * 1024 else { throw CheckedArchive.Failure.tooLarge }
        let archive = try Archive(url: url, accessMode: .read)
        let index = try CheckedArchive.Index(archive)
        _ = try CheckedArchive.total(index.entries, limit: 128 * 1024 * 1024)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func extract(_ entry: Entry) throws -> URL {
            let path = dir.appendingPathComponent(UUID().uuidString)
            try CheckedArchive.write(entry, from: archive, to: path, limit: 128 * 1024 * 1024)
            return path
        }
        guard let first = try WorkbookSheetNames.ordered(archive: archive, index: index, directory: dir).first,
              let sheet = index[first.0] else { throw CheckedArchive.Failure.invalid }
        let strings = try index["xl/sharedStrings.xml"].map { try SharedStringsReader.read(extract($0)) } ?? []
        let uses1904 = try index["xl/workbook.xml"].map { try SalaryTrustWorkbookDates.read(extract($0)) } ?? false
        var form = Self(title: "", month: "", accounts: [])
        var start: Int?
        try WorksheetReader.read(extract(sheet), sharedStrings: strings, transformCell: { col, type, value in
            if let start, (13...15).contains(col - start) { return SalaryTrustExcelDate.text(value, cellType: type, uses1904: uses1904) }
            return value
        }) { row in
            func cell(_ i: Int) -> String { row.indices.contains(i) ? row[i].trimmingCharacters(in: .whitespacesAndNewlines) : "" }
            if let start {
                let cells = Self.fields.indices.map { cell(start + $0) }
                if cells.contains(where: { !$0.isEmpty }) { form.accounts.append(cells) }
            } else if let first = row.indices.first(where: { !cell($0).isEmpty }) {
                if Self.fields.indices.allSatisfy({ ArabicText.normalize(cell(first + $0)) == ArabicText.normalize(Self.fields[$0]) }) {
                    start = first
                } else { form.title = cell(first) }
            }
        }
        guard start != nil else { throw SalaryTrust.invalid(tr("عناوين الورقة الأولى لا تطابق نموذج تصفير حساب.", "The first sheet does not match the account zeroing form.")) }
        if let separator = form.title.range(of: " / ", options: .backwards) {
            form.month = String(form.title[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
            form.title = String(form.title[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        try form.validate()
        return form
    }

    func report() -> ReportSheet {
        let widths: [Double] = [16,45,61,39,77,36,27,118,33,53,46,29,35,57,57,57].map { Double($0) / 4 }
        let columns = Self.fields.indices.map { ReportSheet.Column(title: Self.fields[$0], width: widths[$0], kind: .text) }
        return ReportSheet(header: "تصفير حساب", title: [title, month].filter { !$0.isEmpty }.joined(separator: " / "), columns: columns, rows: accounts,
                           amounts: Array(repeating: 0, count: accounts.count), showTotal: false, accountZeroLayout: true)
    }
}
