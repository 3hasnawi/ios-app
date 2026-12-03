import Foundation

/// معاينة تنسيق محلية فقط؛ لا تقرأ المبالغ ولا تحفظ القالب أو تصدر كتاباً معتمداً.
nonisolated enum LetterTemplateQuickPreview {
    private static func displayed(_ text: String, placeholder: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? placeholder : CustomTransferTemplate.formatBodyNumbers(text)
    }
    static func body(_ input: String, monthValues: [String: String] = [:], original: Bool = false) throws -> String {
        let normalized = displayed(input, placeholder: original ? "" : tr("متن الكتاب", "Letter body"))
        let pattern = try NSRegularExpression(pattern: "\\{\\{([^{}]+)\\}\\}")
        let matches = pattern.matches(in: normalized, range: NSRange(normalized.startIndex..., in: normalized))
        let result = NSMutableString(string: normalized)
        for match in matches.reversed() {
            let key = (normalized as NSString).substring(with: match.range(at: 1))
            result.replaceCharacters(in: match.range, with: monthValues[key] ?? (original ? "{{\(key)}}" : "«\(key)»"))
        }
        return result as String
    }
    static func make(template: CustomTransferTemplate, month: String, includeAccount: Bool = false, linkedAmount: Double? = nil, original: Bool = false, builtIn: Bool = false) throws -> URL {
        func field(_ text: String, placeholder: String) -> String { displayed(text, placeholder: original ? "" : placeholder) }
        guard (-60...60).contains(template.signatureVerticalOffset ?? 0),
              (-30...30).contains(template.signatureHorizontalOffset ?? 0),
              (template.fontSizes ?? [:]).allSatisfy({ key, value in
                  CustomTransferTemplate.FontPart.allCases.contains(where: { $0.rawValue == key }) && (8...24).contains(value)
              }) else { throw CustomTransferTemplate.invalid(tr("راجع أحجام الخط وموضع التواقيع.", "Review font sizes and signature positions.")) }
        let bodyMonth = try TransferLetterCustomValues.bodyMonth(template.bodyMonth, source: month)
        var monthValues: [String: String] = [:]
        if !bodyMonth.isEmpty {
            let values = try TransferWordValues.make(month: bodyMonth, amount: 0, custom: .init(), requested: ["MONTH", "YEAR"])
            monthValues["الشهر"] = values["MONTH"]
            monthValues["السنة"] = values["YEAR"].map(ReportSheet.easternDigits)
        }
        if includeAccount && !template.account.isEmpty { monthValues["الحساب"] = template.account }
        if let link = template.transferLink { monthValues["المستفيد"] = link.entity; monthValues["المصرف والفرع"] = link.branch }
        if let linkedAmount {
            let amount = try TransferWordValues.make(month: month, amount: linkedAmount, custom: .init(), requested: ["AMOUNT", "AMOUNT_WORDS"])
            monthValues["المبلغ"] = amount["AMOUNT"].map(ReportSheet.easternDigits); monthValues["المبلغ كتابة"] = amount["AMOUNT_WORDS"]
        }
        let dates = try LetterIssueDates(template: template)
        let date = dates.outgoing
        var signers = [template.firstSigner, template.secondSigner, template.thirdSigner]
        if !original && signers.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            signers[0] = tr("التوقيع", "Signature")
        }
        // الإدخال متعدد الأسطر غير المكتمل يبقى قابلاً للمعاينة، دون حفظه أو اعتباره توقيعاً مكتملاً.
        signers = signers.map { value in
            let parts = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count > 1 else { return value }
            guard parts.count <= 3 else { return tr("توقيع غير مكتمل", "Incomplete signature") }
            return (0..<3).map { index in index < parts.count && !parts[index].isEmpty ? parts[index] : "…" }.joined(separator: "\n")
        }
        let signatures = try signers.allSatisfy(\.isEmpty) ? ["", "", ""] : CustomTransferTemplate.signatureCells(signers, date: dates.committee)
        let header = field(template.header, placeholder: tr("الترويسة", "Header"))
        let number = field(template.number, placeholder: tr("العدد", "Reference"))
        let recipient = field(template.recipient, placeholder: tr("الجهة", "Recipient"))
        let subject = field(template.subject, placeholder: tr("الموضوع", "Subject"))
        let footer = field(template.footer, placeholder: tr("نسخة منه إلى", "Copies to"))
        var blocks: [TransferWordDocument.Block] = [
            .paragraph(.init(text: header, font: "Times New Roman", halfPoints: template.halfPoints(.header, default: 32), bold: true)),
            .paragraph(.init(text: TransferWordGroupDraft.referenceText(number: number, date: date, adaptivePDF: true), font: "Times New Roman", halfPoints: template.halfPoints(.reference, default: 30), bold: true)),
            .paragraph(.init(text: "إلى / " + recipient, font: "Arial", halfPoints: template.halfPoints(.recipient, default: 32), bold: true, centered: true)),
            .paragraph(.init(text: "م / " + subject, font: "Arial", halfPoints: template.halfPoints(.subject, default: 32), bold: true, centered: true)),
            .paragraph(TransferWordGroupDraft.bodyParagraph(try body(template.body, monthValues: monthValues, original: original), template: template))
        ]
        if let attachments = template.attachmentParagraph {
            if builtIn {
                blocks.append(.paragraph(.init(text: attachments, halfPoints: template.halfPoints(.attachments, default: 22))))
            } else {
                blocks.append(contentsOf: TransferAdaptivePDF.customAttachmentBlocks(attachments))
            }
        }
        blocks.append(.table(.init(headers: [], rows: [signatures], font: "Times New Roman", halfPoints: template.halfPoints(.signatures, default: 32), columnWeights: [1, 1, 1], showBorders: false)))
        blocks.append(.paragraph(.init(text: TransferWordGroupDraft.footerWritingSpace(footer, adaptivePDF: true), halfPoints: template.halfPoints(.footer, default: 24), bold: true)))
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("letter-template-preview-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let url = dir.appendingPathComponent("preview.pdf")
        do {
            try TransferAdaptivePDF.write(blocks: blocks, destination: url, sakkalBold: nil, group: false,
                signatureOffset: template.signatureVerticalOffset ?? 0,
                signatureHorizontalOffset: template.signatureHorizontalOffset ?? 0, template: template)
            return url
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }
}
