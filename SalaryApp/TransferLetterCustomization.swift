import Foundation

/// القيم nil تعني استخدام نص القالب أو القيمة العامة، لا استبدال النص بنص فارغ.
nonisolated struct TransferLetterCustomization: Codable, Equatable, Sendable {
    var manualCommittee: Bool? = nil
    var header: String?
    var committeeFirst: String?
    var committeeSecond: String?
    var committeeThird: String?
    var footer: String?
    var fixedNumber: String? = nil
    var foodContractReference: String? = nil
    var bodyTemplate: String? = nil
    var signatureOffset: Int? = nil
    var bodyMonth: String? = nil
    var outgoingMonth: String? = nil
    var committeeDateFirst: String? = nil
    var committeeDateSecond: String? = nil
    var committeeDateThird: String? = nil
    var beneficiaryAccount: String? = nil
    var beneficiarySource: String? = nil
    var beneficiaryOriginal: String? = nil
    var beneficiaryReference: String? = nil
    /// قالب الكتاب الموحد؛ nil يبقي تخصيصات الإصدارات السابقة كما هي.
    var letterTemplate: CustomTransferTemplate? = nil

    func applying(over base: Self) -> Self {
        var result = base
        result.manualCommittee = manualCommittee ?? base.manualCommittee
        result.header = header ?? base.header
        result.committeeFirst = committeeFirst ?? base.committeeFirst
        result.committeeSecond = committeeSecond ?? base.committeeSecond
        result.committeeThird = committeeThird ?? base.committeeThird
        result.footer = footer ?? base.footer
        result.fixedNumber = fixedNumber ?? base.fixedNumber
        result.foodContractReference = foodContractReference ?? base.foodContractReference
        result.bodyTemplate = bodyTemplate ?? base.bodyTemplate
        result.signatureOffset = signatureOffset ?? base.signatureOffset
        result.bodyMonth = bodyMonth ?? base.bodyMonth
        result.outgoingMonth = outgoingMonth ?? base.outgoingMonth
        result.committeeDateFirst = committeeDateFirst ?? base.committeeDateFirst
        result.committeeDateSecond = committeeDateSecond ?? base.committeeDateSecond
        result.committeeDateThird = committeeDateThird ?? base.committeeDateThird
        result.beneficiaryAccount = beneficiaryAccount ?? base.beneficiaryAccount
        result.beneficiarySource = beneficiarySource ?? base.beneficiarySource
        result.beneficiaryOriginal = beneficiaryOriginal ?? base.beneficiaryOriginal
        result.beneficiaryReference = beneficiaryReference ?? base.beneficiaryReference
        result.letterTemplate = letterTemplate ?? base.letterTemplate
        return result
    }
}

/// إعدادات مستقلة عن بيانات الرواتب. الشهر لا يُحفظ هنا: يُختار من الأشهر المستوردة
/// ويحدد بيانات الكتاب وملف التحويل معاً.
nonisolated struct TransferLetterCustomizationStore: Codable, Equatable, Sendable {
    static let settingsKey = "transferLetterCustomizations"
    struct BankCommittee: Codable, Equatable, Sendable {
        var first, second, third: String
    }
    var bankCommittee: BankCommittee? = nil
    var common = TransferLetterCustomization()
    var individual: [String: TransferLetterCustomization] = [:]
    /// بصمات المراجع التي استُخرجت منها الإعدادات؛ تحفظ مع النسخة الاحتياطية.
    var wordReferenceHashes: [String: String]? = nil

    // Only replace fields owned by this version. Preserve Windows extensions at every level.
    func encoded(over original: Data) throws -> Data {
        if original.isEmpty { return try JSONEncoder().encode(self) }
        let old = try JSONDecoder().decode(Self.self, from: original)
        typealias Object = [String: Any]
        func object(_ data: Data) throws -> Object {
            guard let value = try JSONSerialization.jsonObject(with: data) as? Object else { throw CocoaError(.fileReadCorruptFile) }
            return value
        }
        func merge(_ raw: Object, _ before: Object, _ after: Object) -> Object {
            var result = raw
            for key in before.keys where after[key] == nil { result.removeValue(forKey: key) }
            for (key, value) in after {
                if let child = value as? Object {
                    result[key] = merge(raw[key] as? Object ?? [:], before[key] as? Object ?? [:], child)
                } else { result[key] = value }
            }
            return result
        }
        let merged = try merge(object(original), object(JSONEncoder().encode(old)), object(JSONEncoder().encode(self)))
        let data = try JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys])
        guard try JSONDecoder().decode(Self.self, from: data) == self else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    var hasUnifiedTemplates: Bool { common.letterTemplate != nil || individual.values.contains { $0.letterTemplate != nil } }

    func validateUnifiedTemplates() throws {
        if let template = common.letterTemplate { try template.validate() }
        for (id, value) in individual {
            if let template = value.letterTemplate {
                try template.validate()
                guard [template.header, template.number, template.recipient, template.subject, template.footer].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw CustomTransferTemplate.invalid() }
                try TransferLetterBody.validate(template.body, for: id)
                let names = [template.firstSigner, template.secondSigner, template.thirdSigner]
                if names.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    _ = try CustomTransferTemplate.signatureCells(names, date: " / ١ / ٢٠٢٦")
                }
            }
        }
    }

    func customHeading(_ draft: CustomTransferTemplate, newLetter: Bool = false) -> CustomTransferTemplate {
        let legacy = CustomTransferTemplate.legacyHeading
        let header = draft.header.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard newLetter || header == legacy else { return draft }
        let group = effective(for: "other_banks_group")
        let text = group.letterTemplate?.header ?? group.header ?? ""
        var result = draft
        result.header = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? CustomTransferTemplate.standardHeading : text
        if let size = group.letterTemplate?.fontSizes?["header"], result.fontSizes?["header"] == nil {
            var sizes = result.fontSizes ?? [:]
            sizes["header"] = size
            result.fontSizes = sizes
        }
        return result
    }

    func effective(for id: String) -> TransferLetterCustomization {
        var result = (individual[id] ?? TransferLetterCustomization()).applying(over: common)
        bindCommittee(&result)
        if let header = result.header { result.header = CustomTransferTemplate.completeHeading(header) }
        if let header = result.letterTemplate?.header { result.letterTemplate?.header = CustomTransferTemplate.completeHeading(header) }
        // العدد ومرجع عقد الإطعام موحّدان لجميع الكتب.
        result.fixedNumber = common.fixedNumber
        result.foodContractReference = common.foodContractReference
        return result
    }

    /// التطبيق على الكل يستبدل التخصيصات السابقة للحقول نفسها فقط.
    mutating func applyToAll(_ changes: TransferLetterCustomization) {
        common = changes.applying(over: common)
        for key in Array(individual.keys) {
            guard var value = individual[key] else { continue }
            if changes.header != nil { value.header = nil }
            if changes.committeeFirst != nil { value.committeeFirst = nil }
            if changes.committeeSecond != nil { value.committeeSecond = nil }
            if changes.committeeThird != nil { value.committeeThird = nil }
            if changes.footer != nil { value.footer = nil }
            if changes.fixedNumber != nil { value.fixedNumber = nil }
            if changes.foodContractReference != nil { value.foodContractReference = nil }
            if changes.bodyTemplate != nil { value.bodyTemplate = nil }
            if changes.signatureOffset != nil { value.signatureOffset = nil }
            if changes.bodyMonth != nil { value.bodyMonth = nil }
            if changes.outgoingMonth != nil { value.outgoingMonth = nil }
            if changes.committeeDateFirst != nil { value.committeeDateFirst = nil }
            if changes.committeeDateSecond != nil { value.committeeDateSecond = nil }
            if changes.committeeDateThird != nil { value.committeeDateThird = nil }
            if changes.beneficiaryAccount != nil { value.beneficiaryAccount = nil; value.beneficiarySource = nil; value.beneficiaryOriginal = nil; value.beneficiaryReference = nil }
            if changes.letterTemplate != nil { value.letterTemplate = nil }
            bindCommittee(&value)
            individual[key] = value
        }
    }

    // Only built-in letters use this store. Custom drafts keep their own signatures.
    private func bindCommittee(_ value: inout TransferLetterCustomization) {
        func lines(_ text: String?) -> String {
            (text ?? "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        }
        let first = lines(bankCommittee?.first), second = lines(bankCommittee?.second), third = lines(bankCommittee?.third)
        value.manualCommittee = false
        value.committeeFirst = first
        value.committeeSecond = second
        value.committeeThird = third
        value.letterTemplate?.firstSigner = first
        value.letterTemplate?.secondSigner = second
        value.letterTemplate?.thirdSigner = third
    }

    mutating func saveTemplate(_ form: CustomTransferTemplate, original _: CustomTransferTemplate?,
                               changes: TransferLetterCustomization, for id: String) {
        var update = changes
        update.letterTemplate = form
        apply(update, to: id)
    }

    mutating func apply(_ changes: TransferLetterCustomization, to id: String) {
        var value = changes.applying(over: individual[id] ?? TransferLetterCustomization())
        bindCommittee(&value)
        individual[id] = value
    }
}
