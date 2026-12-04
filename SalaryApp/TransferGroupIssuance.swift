import Foundation

/// مقارنة تأكيد المجموعة الحالي مع الشهر نفسه أو آخر شهر مؤكّد سابق.
nonisolated enum TransferGroupIssuance {
    struct Change: Identifiable {
        let id: String
        let title: String
        let details: [String]
    }
    enum Failure: LocalizedError {
        case ambiguous
        var errorDescription: String? { tr("تعذّر تدقيق المجموعة لوجود جهات متكررة أو هوية غير واضحة.", "Could not review the group because sources are duplicated or ambiguous.") }
    }
    static func latest(records: [TransferIssuedRecord], category: TransferCategory, month: String) -> TransferIssuedRecord? {
        var result: TransferIssuedRecord?
        for record in records where record.groupCategory == category.rawValue && record.month == month {
            if let previous = result, previous.confirmedAt > record.confirmedAt { continue }
            result = record
        }
        return result
    }
    static func previous(records: [TransferIssuedRecord], category: TransferCategory, month: String) -> TransferIssuedRecord? {
        let target = MonthName.sortKey(month)
        guard target > 0 else { return nil }
        var result: TransferIssuedRecord?
        for record in records where record.groupCategory == category.rawValue {
            let candidate = MonthName.sortKey(record.month)
            guard candidate > 0, candidate < target else { continue }
            if let previous = result {
                let previousMonth = MonthName.sortKey(previous.month)
                if previousMonth > candidate || (previousMonth == candidate && previous.confirmedAt > record.confirmedAt) { continue }
            }
            result = record
        }
        return result
    }
    static func differences(old: [TransferIssuedLine], current: [TransferIssuedLine]) throws -> [Change] {
        func index(_ values: [TransferIssuedLine]) throws -> [String: TransferIssuedLine] {
            var result: [String: TransferIssuedLine] = [:]
            for value in values {
                guard let key = value.sourceIdentity, !key.isEmpty, result[key] == nil else { throw Failure.ambiguous }
                result[key] = value
            }
            return result
        }
        let before = try index(old), now = try index(current)
        var changes: [Change] = []
        for item in current {
            guard let key = item.sourceIdentity else { throw Failure.ambiguous }
            guard let previous = before[key] else {
                changes.append(Change(id: "new|" + key, title: item.title, details: [tr("جهة جديدة · المبلغ \(Money.format(item.amount))", "New entity · amount \(Money.format(item.amount))")]))
                continue
            }
            var details: [String] = []
            if previous.amount != item.amount { details.append(tr("المبلغ: \(Money.format(previous.amount)) ← \(Money.format(item.amount))", "Amount: \(Money.format(previous.amount)) → \(Money.format(item.amount))")) }
            if previous.count != item.count { details.append(tr("عدد المنتسبين: \(Num.format(previous.count)) ← \(Num.format(item.count))", "People: \(Num.format(previous.count)) → \(Num.format(item.count))")) }
            func accountKey(_ value: String?) -> String {
                ArabicText.latinDigits(value ?? "").uppercased().filter { !$0.isWhitespace && $0 != "-" }
            }
            func masked(_ value: String?) -> String {
                let number = accountKey(value)
                return number.isEmpty ? tr("غير متوفر", "Unavailable") : "••••" + String(number.suffix(4))
            }
            let beforeName = previous.beneficiary ?? previous.title
            let currentName = item.beneficiary ?? item.title
            if accountKey(previous.iban) != accountKey(item.iban) {
                details.append(tr("IBAN: \(masked(previous.iban)) ← \(masked(item.iban))", "IBAN: \(masked(previous.iban)) → \(masked(item.iban))"))
            }
            if accountKey(previous.localAccount) != accountKey(item.localAccount) {
                details.append(tr("الحساب المحلي: \(masked(previous.localAccount)) ← \(masked(item.localAccount))", "Local account: \(masked(previous.localAccount)) → \(masked(item.localAccount))"))
            }
            if ArabicText.normalize(previous.branch) != ArabicText.normalize(item.branch) {
                details.append(tr("المصرف أو الفرع: \(previous.branch) ← \(item.branch)", "Bank or branch: \(previous.branch) → \(item.branch)"))
            }
            if accountKey(previous.swift) != accountKey(item.swift) {
                details.append(tr("تغيّر رمز SWIFT.", "SWIFT code changed."))
            }
            if ArabicText.normalize(beforeName) != ArabicText.normalize(currentName) {
                details.append(tr("المستفيد: \(beforeName) ← \(currentName)", "Beneficiary: \(beforeName) → \(currentName)"))
            }
            if previous.detailHash != item.detailHash && previous.detailHash != nil && item.detailHash != nil {
                details.append(tr("تغيّرت تفاصيل قائمة الأسماء أو الرتب أو المبالغ.", "Name list details, ranks, or individual amounts changed."))
            }
            if previous.detailHash == nil && key.hasPrefix("deduction|") {
                details.append(tr("التأكيد السابق لا يحتوي بصمة قائمة الأسماء؛ راجع القائمة.", "The previous confirmation has no name-list fingerprint; review the list."))
            }
            if !details.isEmpty { changes.append(Change(id: "changed|" + key, title: item.title, details: details)) }
        }
        for item in old {
            guard let key = item.sourceIdentity else { throw Failure.ambiguous }
            if now[key] == nil {
                changes.append(Change(id: "missing|" + key, title: item.title, details: [tr("جهة غير موجودة في المجموعة الحالية · المبلغ السابق \(Money.format(item.amount))", "Entity absent from the current group · previous amount \(Money.format(item.amount))")]))
            }
        }
        return changes
    }
}
