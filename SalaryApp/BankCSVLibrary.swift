import Foundation

nonisolated struct BankCSVPayment: Codable, Equatable, Sendable {
    var beneficiary: String
    var amount: Int64
    var bank: String
    var bic: String
    var iban: String
    func validate(forTransfer: Bool = false) throws {
        if forTransfer && !TransferRules.swiftMatchesIBAN(bic, iban) {
            throw BankCSVLibrary.error(tr("السويفت لا يطابق مصرف الآيبان.", "SWIFT does not match the IBAN bank."))
        }
        let chars = Array(iban.utf8)
        guard amount > 0, amount <= 999_999_999_999_999, !beneficiary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, TransferRules.safeField(beneficiary),
              !bank.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, TransferRules.validBIC(bic),
              TransferRules.validIBAN(iban), chars.count == 23, iban.hasPrefix("IQ"),
              chars[2..<4].allSatisfy({ (48...57).contains($0) }), chars[4..<8].allSatisfy({ (65...90).contains($0) }),
              chars[8..<11].allSatisfy({ (48...57).contains($0) }) else {
            throw BankCSVLibrary.error(tr("راجع المستفيد والمبلغ والمصرف والآيبان والسويفت.", "Check the beneficiary, amount, bank, IBAN and SWIFT."))
        }
    }
    var bankCode: String { String(iban.dropFirst(4).prefix(4)) }
}

nonisolated struct BankCSVBatch: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var filename: String
    var payer: String
    var account: String
    var information: String
    var rows: [BankCSVPayment]

    func validate(forTransfer: Bool = false) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !rows.isEmpty, rows.count <= 100_000,
              !payer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !information.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              TransferRules.safeField(payer), TransferRules.validIBAN(account), TransferRules.safeField(information) else {
            throw BankCSVLibrary.error(tr("راجع اسم الدفعة وبيانات الدافع والحوالة.", "Check the batch name, payer and remittance."))
        }
        for (index, row) in rows.enumerated() {
            do { try row.validate(forTransfer: forTransfer) }
            catch { throw BankCSVLibrary.error(tr("السجل \(index + 1) · ", "Record \(index + 1) · ") + error.localizedDescription) }
        }
    }
}

nonisolated struct BankCSVLibrary: Codable, Sendable {
    static func error(_ message: String) -> NSError {
        NSError(domain: "BankCSV", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    static let key = "bankCSVNamedBatchesV1"
    var version = 1
    var batches: [BankCSVBatch] = []

    static func read(_ data: Data?) throws -> Self {
        guard let data else { return Self() }
        let library = try JSONDecoder().decode(Self.self, from: data)
        guard library.version == 1, Set(library.batches.map(\.id)).count == library.batches.count else {
            throw BankCSVLibrary.error(tr("تعذّرت قراءة الدفعات المحفوظة.", "Could not read saved batches."))
        }
        for batch in library.batches { try batch.validate() }
        return library
    }

    static func backupCount(_ settings: [String: Data]) throws -> Int? {
        guard let plist = settings[key] else { return nil }
        guard let data = try PropertyListSerialization.propertyList(from: plist, format: nil) as? Data else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try read(data).batches.count
    }
}
