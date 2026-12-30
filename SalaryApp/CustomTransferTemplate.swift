import Foundation

/// قالب المستخدم مستقل عن مبالغ الشهر؛ تُقرأ المبالغ مجدداً عند إعداد كل كتاب.
nonisolated struct CustomTransferTemplate: Codable, Identifiable, Equatable, Sendable {
    static let legacyHeading = "جمهورية العراق\nوزارة الداخلية\nقيادة شرطة محافظة الأنبار\nقسم الحسابات"
    static let standardHeading = "جمهورية العراق\nوزارة الــداخليــة\nوكالة الــوزارة لشؤون الشرطــــة\nقــيادة شرطــة محافظــــة الانبار\nقسم الحسابات"
    static func completeHeading(_ header: String) -> String {
        let text = header.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text == legacyHeading ? standardHeading : header
    }

    enum Source: String, Codable, CaseIterable, Sendable { case none, manual, payroll, execution }
    enum BodyAlignment: String, Codable, CaseIterable, Sendable { case justified, right, center, left }
    enum Kashida: String, Codable, CaseIterable, Sendable { case none, low, medium, high }
    enum FontPart: String, CaseIterable, Identifiable, Sendable {
        case header, reference, recipient, subject, salutation, body, closing, attachments, signatures, footer, table
        var id: String { rawValue }
        var title: String {
            switch self {
            case .header: tr("الترويسة", "Header")
            case .reference: tr("العدد والتاريخ", "Reference and date")
            case .recipient: tr("الجهة المرسل إليها", "Recipient")
            case .subject: tr("الموضوع", "Subject")
            case .salutation: tr("التحية", "Salutation")
            case .body: tr("المتن", "Body")
            case .closing: tr("عبارة الختام", "Closing")
            case .attachments: tr("المرفقات", "Attachments")
            case .signatures: tr("التواقيع", "Signatures")
            case .footer: tr("نسخة منه إلى", "Copies to")
            case .table: tr("جدول الكتاب", "Letter table")
            }
        }
    }
    enum BodySpacing: String, Codable, CaseIterable, Sendable { case compact, medium, wide }
    var id = UUID()
    var title = ""
    var header = ""
    var number = ""
    var recipient = ""
    var subject = ""
    var body = ""
    var footer = ""
    var firstSigner = ""
    var secondSigner = ""
    var thirdSigner = ""
    var source: Source = .none
    var sourceName = ""
    var account = ""
    // Optional fields keep templates created by older versions readable.
    var bodyAlignment: BodyAlignment? = nil
    var bodyKashida: Kashida? = nil
    var fontSizes: [String: Int]? = nil
    var bodySpacing: BodySpacing? = nil
    var bodyBold: Bool? = nil
    var signatureVerticalOffset: Int? = nil
    var signatureHorizontalOffset: Int? = nil
    static let defaultOpening = "تحية طيبة .."
    static let defaultClosing = "للتفضل بالاطلاع وإجراء اللازم وإعلامنا... مع التقدير."
    var openingText: String?
    var closingText: String?
    struct BeneficiaryLink: Codable, Equatable, Sendable {
        var entity: String
        var branch: String
        var entryId: String?
        var individualOnly: Bool? = nil
        var inactive: Bool? = nil
    }
    var transferLink: BeneficiaryLink?
    static let linkedBody = "نرجو تحويل مبلغ قدره ({{المبلغ}}) ({{المبلغ كتابة}}) إلى حساب {{المستفيد}} المرقم ({{الحساب}}) لدى {{المصرف والفرع}} عن شهر {{الشهر}} {{السنة}}."
    var treasuryItems: [String]?
    var attachments: String? = nil
    var foodContractReference: String? = nil
    var bodyMonth: String? = nil
    var outgoingMonth: String? = nil
    var outgoingDate: String? = nil
    var committeeDate: String? = nil

    static let settingsKey = "customTransferTemplatesV1"
    struct BeneficiaryDefaults: Codable, Equatable {
        var attachments: String
        var copies: String
    }
    private struct Archive: Codable {
        var version: Int
        var templates: [CustomTransferTemplate]
        var beneficiaryDefaults: [String: BeneficiaryDefaults]?
    }
    static func defaultsKey(entity: String, account: String) -> String {
        ArabicText.normalize(entity) + "|" + ArabicText.latinDigits(account).uppercased().filter { !$0.isWhitespace && $0 != "-" }
    }
    static func defaults(entity: String, account: String, data: Data) throws -> BeneficiaryDefaults? {
        guard !data.isEmpty else { return nil }
        return try JSONDecoder().decode(Archive.self, from: data).beneficiaryDefaults?[defaultsKey(entity: entity, account: account)]
    }
    // Only the edited draft and the beneficiary profile it would overwrite can conflict.
    static func mergingDraft(_ edited: Self, opening: Data, latest: Data, creating: Bool) throws -> Data {
        let templates = try decode(latest)
        let current = templates.first { $0.id == edited.id }
        let before = opening == latest ? current : try decode(opening).first { $0.id == edited.id }
        guard creating == (before == nil), current == before else {
            if current == nil {
                throw invalid(tr("حُذفت المسودة. يمكنك نسخ نصك قبل الإغلاق.", "This draft was deleted. Copy your text before closing."))
            }
            throw invalid(tr("تغيّرت المسودة. انسخ تعديلاتك وراجع النسخة الأحدث.", "This draft changed. Copy your edits and review the latest version."))
        }
        if let link = edited.transferLink,
           try defaults(entity: link.entity, account: edited.account, data: opening) != defaults(entity: link.entity, account: edited.account, data: latest) {
            throw invalid(tr("تغيّرت إعدادات المستفيد. انسخ تعديلاتك وراجع المسودة.", "Beneficiary settings changed. Copy your edits and review the draft."))
        }
        return try saving(edited, in: latest, templates: templates)
    }

    static func saving(_ edited: Self, in data: Data) throws -> Data {
        try saving(edited, in: data, templates: decode(data))
    }

    private static func saving(_ edited: Self, in data: Data, templates original: [Self]) throws -> Data {
        var templates = original
        if let index = templates.firstIndex(where: { $0.id == edited.id }) { templates[index] = edited }
        else { templates.append(edited) }
        var defaults = data.isEmpty ? nil : try JSONDecoder().decode(Archive.self, from: data).beneficiaryDefaults
        if let link = edited.transferLink {
            var profiles = defaults ?? [:]
            profiles[defaultsKey(entity: link.entity, account: edited.account)] = .init(attachments: edited.attachments ?? "", copies: edited.footer)
            defaults = profiles
        }
        let encoded = try JSONEncoder().encode(Archive(version: 1, templates: templates, beneficiaryDefaults: defaults))
        _ = try decode(encoded)
        return encoded
    }
    static func decode(_ data: Data) throws -> [Self] {
        if data.isEmpty { return [] }
        // لا نكتب فوق حقول أضافها إصدار أحدث لا يفهمه هذا الإصدار.
        let known: Set<String> = ["id", "title", "header", "number", "recipient", "subject", "body", "footer", "firstSigner", "secondSigner", "thirdSigner", "source", "sourceName", "account", "bodyAlignment", "bodyKashida", "fontSizes", "bodySpacing", "bodyBold", "signatureVerticalOffset", "signatureHorizontalOffset", "attachments", "foodContractReference", "bodyMonth", "outgoingMonth", "outgoingDate", "committeeDate", "openingText", "closingText", "treasuryItems", "transferLink"]
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys).isSubset(of: ["version", "templates", "beneficiaryDefaults"]),
              let records = root["templates"] as? [[String: Any]],
              records.allSatisfy({ Set($0.keys).isSubset(of: known) }) else { throw invalid() }
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.version == 1,
              Set(archive.templates.map(\.id)).count == archive.templates.count else { throw invalid() }
        for template in archive.templates { try template.validate() }
        return archive.templates
    }
    static func encode(_ templates: [Self]) throws -> Data {
        let data = try JSONEncoder().encode(Archive(version: 1, templates: templates))
        _ = try decode(data)
        return data
    }
    static func invalid(_ message: String = "تعذّرت قراءة قالب الكتاب أو بياناته؛ لم تُستبدل البيانات.") -> NSError {
        NSError(domain: "CustomTransferTemplate", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    /// القوالب القديمة تخزن الاسم فقط، أما الحقل الجديد فيحتوي الصفة والاسم والمنصب.
    static let committeeMonths = ["كانون الثاني", "شباط", "آذار", "نيسان", "أيار", "حزيران", "تموز", "آب", "أيلول", "تشرين الأول", "تشرين الثاني", "كانون الأول"]

    static func committeeMonthYear(_ date: String, signer: Int) -> String {
        let parts = date.components(separatedBy: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3, let month = Int(ArabicText.latinDigits(parts[1])),
              (1...12).contains(month), parts[2].count == 4 else { return date }
        // يعتمد اسم الشهر على خانة التوقيع الأصلية، حتى عند إخفاء بقية الأعضاء.
        let label = signer == 2 ? committeeMonths[month - 1] : parts[1]
        return " / \(label) / \(parts[2])"
    }

    static func signatureCells(_ signers: [String], date fallback: String, overrideDate: String? = nil) throws -> [String] {
        let date = try TransferLetterCustomValues.signatureDate(overrideDate, fallback: fallback, eastern: true)
        guard signers.count == 3 else { throw invalid("راجع حقول التواقيع.") }
        let active = signers.enumerated().filter { !$0.element.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !active.isEmpty else { throw invalid("أدخل توقيعاً واحداً على الأقل.") }
        let legacy = TransferWordGroupDraft.signatureCells(signers, date: date, adaptivePDF: true)
        let rendered = try active.map { index, signer in
            let normalized = signer.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = normalized.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 1 && !parts[0].isEmpty { return legacy[index] }
            guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else {
                throw invalid("اكتب لكل عضو ثلاثة أسطر: العنوان الوظيفي، ثم الاسم، ثم المنصب.")
            }
            return parts.joined(separator: "\n") + "\n" + committeeMonthYear(date, signer: index)
        }
        switch rendered.count {
        case 1: return ["", "", rendered[0]] // العمود الأخير على يسار صفحة الكتاب.
        case 2: return [rendered[0], "", rendered[1]]
        default: return rendered
        }
    }
    func halfPoints(_ part: FontPart, default fallback: Int) -> Int {
        guard let size = fontSizes?[part.rawValue], (8...24).contains(size) else { return fallback }
        return size * 2
    }
    func validate() throws {
        _ = try TransferLetterCustomValues.bodyMonth(bodyMonth, source: "")
        _ = try LetterIssueDates(template: self)
        let values = [title, header, number, recipient, subject, body, footer, firstSigner, secondSigner, thirdSigner, sourceName, account, openingText ?? "", closingText ?? "", attachments ?? "", foodContractReference ?? "", bodyMonth ?? "", outgoingMonth ?? ""]
        if let link = transferLink {
            guard !link.entity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, [link.entity, link.branch, link.entryId ?? ""].allSatisfy({ $0.utf8.count <= 12000 }), !account.isEmpty else { throw Self.invalid() }
        }
        guard (fontSizes ?? [:]).allSatisfy({ key, value in FontPart.allCases.contains(where: { $0.rawValue == key }) && (8...24).contains(value) }),
              (-60...60).contains(signatureVerticalOffset ?? 0), (-30...30).contains(signatureHorizontalOffset ?? 0),
              values.allSatisfy({ $0.utf8.count <= 12_000 && !$0.unicodeScalars.contains(where: { $0.value < 32 && $0.value != 10 && $0.value != 13 && $0.value != 9 }) }),
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Self.invalid() }
    }
    /// وصف اختياري يطبع بعد عبارة الختام؛ لا يرفق ملفاً خارجياً مع الكتاب.
    var attachmentParagraph: String? {
        let heading = "المرفقات:"
        var text = (attachments ?? "").replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix(heading) {
            text = String(text.dropFirst(heading.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return nil }
        return heading + "\n" + Self.formatBodyNumbers(text)
    }
    func render(_ values: [String: String]) throws -> String {
        let pattern = try NSRegularExpression(pattern: "\\{\\{[^{}]+\\}\\}")
        let matches = pattern.matches(in: body, range: NSRange(body.startIndex..., in: body))
        let result = NSMutableString(string: body)
        for match in matches.reversed() {
            let token = (body as NSString).substring(with: match.range)
            let key = String(token.dropFirst(2).dropLast(2))
            guard let value = values[key], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Self.invalid("الحقل \(token) غير متاح؛ راجع مصدر المبلغ أو الحساب.")
            }
            result.replaceCharacters(in: match.range, with: value)
        }
        let output = result as String
        guard !output.contains("{{"), !output.contains("}}") else { throw Self.invalid("راجع الحقول بين الأقواس في متن الكتاب.") }
        return output
    }

    /// تنسيق أرقام المتن المكتوبة يدوياً مع إبقاء IBAN وأرقام الحسابات الطويلة كما هي.
    static func formatBodyNumbers(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "[0-9٠-٩۰-۹]+(?:[,٬][0-9٠-٩۰-۹]{3})*") else { return text }
        let source = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        let ibanPattern = try? NSRegularExpression(pattern: "(?i)(?<![A-Z0-9])IQ(?:[\\s-]*[A-Z0-9]){21}(?![A-Z0-9])")
        let latinText = ArabicText.latinDigits(text)
        let ibanRanges = ibanPattern?.matches(in: latinText, range: NSRange(location: 0, length: (latinText as NSString).length)).map(\.range) ?? []
        let output = NSMutableString(string: text)
        let asciiLetters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for match in matches.reversed() {
            let range = match.range
            if ibanRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) { continue }
            let before = range.location > 0 ? source.substring(with: NSRange(location: range.location - 1, length: 1)) : ""
            let afterIndex = NSMaxRange(range)
            let after = afterIndex < source.length ? source.substring(with: NSRange(location: afterIndex, length: 1)) : ""
            if before.rangeOfCharacter(from: asciiLetters) != nil || after.rangeOfCharacter(from: asciiLetters) != nil { continue }
            let original = source.substring(with: range)
            let digits = ArabicText.latinDigits(original).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "٬", with: "")
            guard digits.count < 13 else { continue }
            let prefix = source.substring(to: range.location).trimmingCharacters(in: .whitespaces)
            let suffix = source.substring(from: afterIndex).trimmingCharacters(in: .whitespaces)
            let datePart = prefix.hasSuffix("/") || suffix.hasPrefix("/") || prefix.hasSuffix("-") || suffix.hasPrefix("-")
            let nearby = String(prefix.suffix(32))
            let amountContext = ["مبلغ", "قيمته", "قيمتها", "مقداره", "دينار"].contains(where: { nearby.contains($0) }) || suffix.hasPrefix("دينار")
            let yearContext = ["سنة", "سنه", "عام"].contains(where: { prefix.hasSuffix($0) })
            var formatted = digits
            if digits.count >= 4 && (amountContext || original.contains(",") || original.contains("٬")) && !yearContext && !datePart,
               let amount = Double(digits), let grouped = try? TransferWordValues.groupedAmount(amount) { formatted = grouped }
            output.replaceCharacters(in: range, with: ReportSheet.easternDigits(formatted))
        }
        return output as String
    }
}

/// تاريخا الطباعة مستقلان عن شهر البيانات وعن بعضهما.
nonisolated struct LetterIssueDates {
    let outgoing: String
    let committee: String

    init(template: CustomTransferTemplate?, legacyMonth: String? = nil, issuedAt: Date = Date()) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Baghdad")!
        let year = calendar.component(.year, from: issuedAt), month = calendar.component(.month, from: issuedAt)
        let automatic = " / \(month) / \(year)"
        let savedMonth = (legacyMonth ?? template?.outgoingMonth ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let reference = try TransferLetterCustomValues.signatureDate(savedMonth.isEmpty ? nil : "/\(savedMonth)/\(year)", fallback: automatic, eastern: true)
        outgoing = try TransferLetterCustomValues.signatureDate(template?.outgoingDate, fallback: reference, eastern: true)
        committee = try TransferLetterCustomValues.signatureDate(template?.committeeDate, fallback: automatic, eastern: true)
    }
}
