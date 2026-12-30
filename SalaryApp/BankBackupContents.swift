import Foundation

extension BackupFormat {
    static func captureSettings(from defaults: UserDefaults = .standard) throws -> [String: Data] {
        try settingsKeys.reduce(into: [:]) { result, key in
            guard let value = try defaults.ledgerObject(forKey: key) else { return }
            if key == ContractTransferArchive.key, (value as? Data)?.isEmpty == true { return }
            result[key] = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
    }

    static func installSettings(_ settings: [String: Data], in defaults: UserDefaults = .standard,
                                domain: String? = Bundle.main.bundleIdentifier) throws {
        var prepared = [String: Any]()
        for (key, data) in settings where settingsKeys.contains(key) {
            let value = try PropertyListSerialization.propertyList(from: data, format: nil)
            if LedgerFiles.keys.contains(key) {
                guard let bytes = value as? Data else { throw BankBackupContents.Failure.format }
                prepared[key] = try LedgerFiles.stage(bytes, key: key)
            } else { prepared[key] = value }
        }
        for (key, value) in prepared { defaults.set(value, forKey: key) }
        if settings[StaffInfo.sourceSizeKey] == nil { defaults.removeObject(forKey: StaffInfo.sourceSizeKey) }
        guard defaults.synchronize() else { throw BankBackupContents.Failure.write }
        if let domain {
            let persisted = defaults.persistentDomain(forName: domain) ?? [:]
            for (key, value) in prepared {
                guard let actual = persisted[key] as? NSObject, actual.isEqual(value) else {
                    throw BankBackupContents.Failure.write
                }
            }
        }
    }
}

nonisolated struct BankBackupContents {
    enum Failure: LocalizedError {
        case format, write
        var errorDescription: String? {
            switch self {
            case .format: tr("تعذّرت قراءة بيانات كشف البنك في النسخة.", "Could not read the bank statement data in this backup.")
            case .write: tr("تعذّر التحقق من حفظ بيانات كشف البنك على الجهاز.", "Could not verify the restored bank statement data on this device.")
            }
        }
    }
    static let keys = ["bankStatementAccountName", "bankStatementIBAN", "bankStatementBranch",
                       "bankStatementLocalAccount", "bankStatementManualAmounts", BankReconciliation.settingsKey]

    // The confirmation sheet only needs bank settings. Other ledgers are verified by restore.
    private struct PreviewSettings: Decodable {
        var values = [String: Data]()
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: LedgerKey.self)
            for name in BankBackupContents.keys {
                let key = LedgerKey(name)
                if fields.contains(key) { values[name] = try fields.decode(Data.self, forKey: key) }
            }
        }
    }

    static func preview(in folder: URL, version: Int) throws -> Self {
        let inline = try Data(contentsOf: folder.appendingPathComponent("settings.json"))
        var settings = try JSONDecoder().decode(PreviewSettings.self, from: inline).values
        if let parts = try BackupLedgerPart.index(in: folder, version: version) {
            for (i, part) in parts.enumerated() where part.kind == "setting" && keys.contains(part.key) {
                guard settings[part.key] == nil, part.size > 0 else { throw BackupError.notBackup }
                settings[part.key] = try part.readData(in: folder, index: i)
            }
        }
        return try Self(settings: settings)
    }

    let hasPayer: Bool
    let hasIBAN: Bool
    let manualMonths: Int
    let taxMonths: Int
    let confirmedPeriods: Int
    let periods: Int

    init(settings: [String: Data]) throws {
        func value<T>(_ key: String, as type: T.Type) throws -> T? {
            guard let data = settings[key] else { return nil } // Older archives can omit these fields.
            guard let value = try PropertyListSerialization.propertyList(from: data, format: nil) as? T else { throw Failure.format }
            return value
        }
        hasPayer = !(try value("bankStatementAccountName", as: String.self) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        hasIBAN = !(try value("bankStatementIBAN", as: String.self) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let manual = try value("bankStatementManualAmounts", as: Data.self) ?? Data()
        let amounts = manual.isEmpty ? [:] : try JSONDecoder().decode([String: BankManualAmounts].self, from: manual)
        manualMonths = amounts.values.filter { $0.employeeRewards != 0 || $0.singleList != 0 || $0.accumulatedLeave != 0 }.count
        let ledger = try BankReconciliation.decode(value(BankReconciliation.settingsKey, as: Data.self) ?? Data())
        taxMonths = ledger.taxMonths?.count ?? 0
        periods = ledger.periods.count
        confirmedPeriods = ledger.periods.filter(\.isConfirmed).count
    }

    var description: String {
        let present = tr("موجود", "Present"), missing = tr("غير موجود", "Absent")
        return tr("اسم الجهة الدافعة: \(hasPayer ? present : missing) · الآيبان: \(hasIBAN ? present : missing)\nأشهر بمبالغ يدوية: \(Num.format(manualMonths)) · فترات المطابقة: \(Num.format(periods)) (معتمدة: \(Num.format(confirmedPeriods)))",
                  "Payer name: \(hasPayer ? present : missing) · IBAN: \(hasIBAN ? present : missing)\nMonths with manual amounts: \(manualMonths) · Reconciliation periods: \(periods) (confirmed: \(confirmedPeriods))") + tr("\nأشهر الأمانات الضريبية: \(Num.format(taxMonths))", "\nTax deposit months: \(Num.format(taxMonths))")
    }
}
