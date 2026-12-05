import Foundation

extension BackupFormat {
    static func captureSettings(from defaults: UserDefaults = .standard) throws -> [String: Data] {
        try settingsKeys.reduce(into: [:]) { result, key in
            guard let value = defaults.object(forKey: key) else { return }
            if key == ContractTransferArchive.key, (value as? Data)?.isEmpty == true { return }
            result[key] = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
    }

    static func installSettings(_ settings: [String: Data], in defaults: UserDefaults = .standard,
                                domain: String? = Bundle.main.bundleIdentifier) throws {
        for (key, data) in settings where settingsKeys.contains(key) {
            let value = try PropertyListSerialization.propertyList(from: data, format: nil)
            defaults.set(value, forKey: key)
        }
        if settings[StaffInfo.sourceSizeKey] == nil {
            defaults.removeObject(forKey: StaffInfo.sourceSizeKey)
        }
        defaults.synchronize()
        // Read the persistent domain, excluding any fallback registered by @AppStorage.
        if let domain {
            let persisted = defaults.persistentDomain(forName: domain) ?? [:]
            for key in BankBackupContents.keys {
                guard let data = settings[key] else { continue }
                let expected = try PropertyListSerialization.propertyList(from: data, format: nil) as AnyObject
                guard let actual = persisted[key] as? NSObject, actual.isEqual(expected) else {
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
