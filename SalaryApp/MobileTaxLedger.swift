import Foundation
import ZIPFoundation

extension MobileTaxMonth {
    nonisolated static func fromFood(_ total: Double, period: Int, judicial: Decimal?) throws -> Self {
        let split = FoodContractReport.Split(total: total)
        let bank = Decimal(split.afterFund)
        var fiscal = Decimal.zero
        var stamp = Decimal.zero
        if period < 202607 {
            guard period >= 202601, let judicial else { throw BankReconciliation.Failure.invalid }
            var exact = bank * 3 / 1000
            NSDecimalRound(&fiscal, &exact, 0, .plain)
            stamp = judicial
        }
        return Self(period: period, gross: Decimal(total), fund: Decimal(split.fund), bank: bank,
                    tax: Decimal(split.tax), fiscal: fiscal, judicial: stamp, company: Decimal(split.company) - fiscal - stamp)
    }

    nonisolated static func readWorkbook(_ url: URL) throws -> [Self] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 32 * 1024 * 1024 else { throw CheckedArchive.Failure.tooLarge }
        let archive = try Archive(url: url, accessMode: .read)
        let index = try CheckedArchive.Index(archive)
        _ = try CheckedArchive.total(index.entries, limit: 128 * 1024 * 1024)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func extract(_ entry: Entry) throws -> URL {
            let file = dir.appendingPathComponent(UUID().uuidString)
            try CheckedArchive.write(entry, from: archive, to: file, limit: 128 * 1024 * 1024)
            return file
        }
        let strings = try index["xl/sharedStrings.xml"].map { try SharedStringsReader.read(extract($0)) } ?? []
        let uses1904 = try index["xl/workbook.xml"].map { try SalaryTrustWorkbookDates.read(extract($0)) } ?? false
        var result: [Self] = []
        for sheet in index.entries where sheet.path.hasPrefix("xl/worksheets/") && sheet.path.hasSuffix(".xml") && !sheet.path.contains("_rels") {
            var header = false, ended = false
            var failure: Error?
            try WorksheetReader.read(extract(sheet), sharedStrings: strings, transformCell: { col, type, value in
                col == 1 ? SalaryTrustExcelDate.text(value, cellType: type, uses1904: uses1904) : value
            }) { row in
                guard !ended, failure == nil else { return }
                func cell(_ i: Int) -> String { row.indices.contains(i) ? row[i].trimmingCharacters(in: .whitespacesAndNewlines) : "" }
                if !header {
                    header = cell(1) == "الشهر" && cell(2).contains("المبلغ الكلي") && cell(5).contains("ضريب") && cell(6).contains("مالي") && cell(7).contains("عدلي")
                    return
                }
                if cell(0).contains("المجموع") || cell(1).contains("مجموع") { ended = true; return }
                if cell(1).isEmpty && cell(2).isEmpty { return }
                let key = MonthName.sortKey(cell(1).replacingOccurrences(of: "/", with: " "))
                func value(_ i: Int) throws -> Decimal {
                    if cell(i).isEmpty && key >= 202607 && (6...7).contains(i) { return 0 }
                    guard let n = AnnualDeductionAmount.parse(cell(i)), n <= 999_999_999_999_999 else { throw BankReconciliation.Failure.invalid }
                    let digits = ArabicText.latinDigits(cell(i)).replacingOccurrences(of: "٬", with: "").replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "٫", with: ".")
                    return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(n)
                }
                do {
                    guard key <= 202611 else { throw SalaryTrust.invalid(tr("السجل السابق ينتهي في تشرين الثاني ٢٠٢٦. تعتمد الأشهر اللاحقة من مطابقة المصرف.", "The opening register ends in November 2026. Later months are saved through bank confirmation.")) }
                    guard result.count < 3612 else { throw BankReconciliation.Failure.invalid }
                    result.append(try Self(period: key, gross: value(2), fund: value(3), bank: value(4), tax: value(5),
                                           fiscal: value(6), judicial: value(7), company: value(8)))
                } catch { failure = error }
            }
            if let failure { throw failure }
        }
        guard !result.isEmpty else { throw SalaryTrust.invalid(tr("تعذرت قراءة أشهر الأمانات الضريبية.", "No tax deposit months were found.")) }
        try validate(result)
        return result.sorted { $0.period < $1.period }
    }
}
