import Foundation

extension AccountZeroForm {
    mutating func useSavedCommandAccount() {
        let defaults = UserDefaults.standard
        let name = ArabicText.normalize(defaults.string(forKey: "bankStatementAccountName") ?? "")
        let expected = ArabicText.normalize(accounts[0][2])
        let iban = ArabicText.latinDigits(defaults.string(forKey: "bankStatementIBAN") ?? "")
            .uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard name.replacingOccurrences(of: "محافظه ", with: "") == expected.replacingOccurrences(of: "محافظه ", with: ""),
              let local = TransferRules.localAccountDigits(iban), iban.dropFirst(4).hasPrefix("RAFB" + accounts[0][6]) else { return }
        accounts[0][4] = local
        accounts[0][7] = iban
    }

    func report() -> ReportSheet {
        let widths: [Double] = [16,45,61,39,77,36,27,118,33,53,46,29,35,57,57,57].map { Double($0) / 4 }
        let columns = Self.fields.indices.map { ReportSheet.Column(title: Self.fields[$0], width: widths[$0], kind: .text) }
        return ReportSheet(header: "تصفير حساب", title: [title, month].filter { !$0.isEmpty }.joined(separator: " / "), columns: columns, rows: accounts,
                           amounts: Array(repeating: 0, count: accounts.count), showTotal: false, accountZeroLayout: true)
    }
}
