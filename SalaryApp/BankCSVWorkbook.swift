import Foundation
import ZIPFoundation

nonisolated struct BankCSVPayment: Sendable {
    let beneficiary: String
    let amount: Int64
    let bank: String
    let bic: String
    let iban: String
    var bankCode: String { String(iban.dropFirst(4).prefix(4)) }
}

nonisolated enum BankCSVWorkbook {
    static func error(_ message: String) -> NSError {
        NSError(domain: "BankCSV", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    static let headings = [
        ["اسم المستلم", "اسم المستفيد", "Beneficiary Name"], ["المبلغ المدفوع", "المبلغ", "Amount"],
        ["المصرف", "اسم المصرف", "Bank"], ["سوفت كود", "سويفت كود", "سويفت", "رمز السويفت", "SWIFT", "SWIFT Code", "BIC", "Receiver BIC"],
        ["رقم الايبان", "ايبان", "IBAN", "Beneficiary Account"]
    ]
    static func read(_ url: URL) throws -> [BankCSVPayment] {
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
        var payments: [BankCSVPayment] = []
        let aliases = headings.map { Set($0.map { ArabicText.normalize($0).lowercased() }) }
        for (path, sheetName) in try WorkbookSheetNames.ordered(archive: archive, index: index, directory: dir) {
            guard let sheet = index[path] else { throw CheckedArchive.Failure.invalid }
            var columns: [Int]?
            var failure: Error?
            var sum: Decimal = 0
            var number = 0
            try WorksheetReader.read(extract(sheet), sharedStrings: strings, onRowNumber: { number = $0 }) { row in
                guard failure == nil else { return }
                let cells = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                do {
                    guard let columns else {
                        let keys = cells.map { ArabicText.normalize($0).lowercased() }
                        let matches = aliases.map { alias in keys.indices.filter { alias.contains(keys[$0]) } }
                        guard matches.filter({ !$0.isEmpty }).count >= 3 else { return }
                        if let invalid = matches.firstIndex(where: { $0.count != 1 }) {
                            let title = "«" + headings[invalid][0] + "»"
                            throw error(matches[invalid].isEmpty
                                ? tr("عمود \(title) مفقود.", "Missing column \(title).")
                                : tr("عنوان العمود \(title) مكرر.", "Duplicate column heading \(title)."))
                        }
                        columns = matches.map { $0[0] }
                        return
                    }
                    if cells.allSatisfy(\.isEmpty) { return }
                    let c = columns.map { cells.indices.contains($0) ? cells[$0] : "" }
                    let amount = ArabicText.number(from: c[1])
                    if c[3].isEmpty && c[4].isEmpty {
                        let labels = cells.enumerated().compactMap { i, value in i != columns[1] && !value.isEmpty ? ArabicText.normalize(value) : nil }
                        if labels.count == 1 && ["المجموع","الاجمالي"].map(ArabicText.normalize).contains(labels[0]) {
                            guard let amount, Decimal(amount) == sum else { throw error(tr("المجموع لا يطابق مبالغ الحوالات.", "Total does not match the payments.")) }
                            return
                        }
                    }
                    guard TransferRules.safeField(c[0]), !c[2].isEmpty else { throw error(tr("راجع اسم المستلم والمصرف.", "Check beneficiary and bank.")) }
                    guard let amount, amount > 0, amount.rounded() == amount else { throw error(tr("راجع المبلغ المدفوع بالدينار.", "Check the amount in dinars.")) }
                    let iban = ArabicText.latinDigits(c[4]).uppercased().filter { !$0.isWhitespace && $0 != "-" }
                    guard !iban.isEmpty else { throw error(tr("خانة الآيبان فارغة.", "The IBAN cell is empty.")) }
                    guard iban.count == 23 else {
                        throw error(tr("طول الآيبان العراقي ٢٣ خانة. عدد الخانات في الملف: \(iban.count).", "An Iraqi IBAN must have 23 characters. Found \(iban.count)."))
                    }
                    guard TransferRules.validIBAN(iban), iban.dropFirst(2).prefix(2).utf8.allSatisfy({ (48...57).contains($0) }),
                          iban.dropFirst(4).prefix(4).utf8.allSatisfy({ (65...90).contains($0) }),
                          iban.dropFirst(8).prefix(3).utf8.allSatisfy({ (48...57).contains($0) }) else {
                        throw error(tr("الآيبان غير صالح. تحقّق من حروفه وأرقامه.", "Invalid Iraqi IBAN. Check its letters and digits."))
                    }
                    guard !c[3].isEmpty else { throw error(tr("خانة السويفت (SWIFT) فارغة.", "The SWIFT cell is empty.")) }
                    guard TransferRules.validBIC(c[3]) else { throw error(tr("صيغة السويفت غير صالحة. راجع الرمز المصرفي المكوّن من ٨ أو ١١ خانة.", "Invalid SWIFT format. Check the 8- or 11-character bank code.")) }
                    guard payments.count < 100_000 else { throw CheckedArchive.Failure.tooLarge }
                    payments.append(.init(beneficiary: c[0], amount: Int64(amount), bank: c[2], bic: c[3].uppercased(), iban: iban))
                    sum += Decimal(Int64(amount))
                } catch {
                    failure = Self.error(tr("الورقة", "Sheet") + " " + sheetName + " · " + tr("الصف", "Row") + " " + String(number) + " · " + error.localizedDescription)
                }
            }
            if let failure { throw failure }
        }
        guard !payments.isEmpty else { throw error(tr("لم توجد حوالات تحت عناوين اسم المستلم والمبلغ والمصرف وسوفت كود ورقم الايبان.", "No payments found under the beneficiary, amount, bank, SWIFT and IBAN headings.")) }
        return payments
    }

    static func files(_ rows: [BankCSVPayment], payer: String, account: String, information: String, date: Date = .now) throws -> [String: Data] {
        let name = payer.trimmingCharacters(in: .whitespacesAndNewlines), info = information.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rows.isEmpty, TransferRules.safeField(name), TransferRules.safeField(info), TransferRules.validIBAN(account) else {
            throw error(tr("راجع اسم الجهة الدافعة ورقم IBAN للدافع وبيانات الحوالة.", "Check payer name, payer IBAN and remittance information."))
        }
        let day = TransferRules.bankValueDay(date)
        var groups: [String: [String]] = [:]
        for (index, row) in rows.enumerated() {
            let prefix = row.bankCode == "RAFB" ? TransferCategory.rafidain.prefix : TransferCategory.otherBanks.prefix
            let line = try TransferRules.bankRow(reference: day + prefix + String(index + 1), day: day, payer: name,
                payerAccount: account, amount: String(row.amount), bic: row.bic, beneficiary: row.beneficiary, iban: row.iban, information: info)
            groups[row.bankCode + "-" + day + ".csv", default: [TransferRules.csvHeader]].append(line)
        }
        return groups.mapValues { Data($0.joined(separator: "\r\n").utf8) }
    }
}
