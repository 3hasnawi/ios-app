import SwiftUI
import UIKit
import CoreText

/// كشف عقد الإطعام: من بند "شركة عراق الجوال" في ورقة الرواتب، مجمّعاً حسب مبلغ الاستقطاع
/// (كم مشترك يُستقطع منه كل مبلغ، ومجموعه)، ثم تفاصيل النسبة:
/// حصة صندوق الشهداء ٣٪ من المجموع، ثم ضريبة ١٫٨٪ من الباقي، والباقي للشركة.
nonisolated enum FoodContractReport {
    static let fundRate = 0.03
    static let taxRate = 0.018

    struct Split: Sendable {
        let total: Double
        var fund: Double { (total * FoodContractReport.fundRate).rounded() }
        var afterFund: Double { total - fund }
        var tax: Double { (afterFund * FoodContractReport.taxRate).rounded() }
        var company: Double { afterFund - tax }
    }

    static func applies(to title: String) -> Bool {
        ArabicText.normalize(title).contains(ArabicText.normalize("الجوال"))
    }

    static func rows(from people: [ReportRow], item: String = "") -> [Row] {
        Dictionary(grouping: people.filter { $0.amount != 0 }, by: \.amount)
            .map { Row(amount: $0.key, people: $0.value, item: item) }
            .sorted { $0.amount < $1.amount }
    }

    struct Row: Sendable, Identifiable {
        var id: Double { amount }
        let amount: Double
        let people: [ReportRow]
        var count: Int { people.count }
        var total: Double { amount * Double(count) }
        let item: String
        let notes: String

        init(amount: Double, people: [ReportRow], item: String) {
            self.item = item
            self.amount = amount
            self.people = people
            self.notes = Set(people.lazy.map(\.note).filter { !$0.isEmpty }).sorted().joined(separator: "، ")
        }
    }

    enum NoteColumn {
        case settlement, secondDeductionName, other

        init(_ header: String) {
            switch ArabicText.matchKey(ArabicText.latinDigits(header)) {
            case ArabicText.matchKey("ملاحظات التسوية"): self = .settlement
            case "اسمالاستقطاع2", "2اسمالاستقطاع": self = .secondDeductionName
            default: self = .other
            }
        }
    }
    static let headers = ["ت", "عدد المشتركين", "مبلغ الاستقطاع", "المجموع", "ملاحظات التسوية"]

    static func title(month: String) -> String {
        let header = UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader
        return "\(header) · كشف عقد الإطعام · شركة عراق الجوال · \(ReportSheet.easternDigits(month))"
    }

    static func fileName(month: String) -> String {
        "كشف عقد الاطعام - \(month)".replacingOccurrences(of: "/", with: "-")
    }

    private static let splitLabels = ["مجموع الاستقطاع", "حصة صندوق الشهداء (٣٪)", "المتبقي بعد حصة الصندوق", "الضريبة (١٫٨٪ من المتبقي)", "صافي حصة شركة عراق الجوال"]

    // MARK: - Excel

    static func writeExcel(_ rows: [Row], month: String, to url: URL) throws {
        let edits = try FoodNoteEdits.current()
        let t = XLSXWriter.self
        let count = rows.reduce(0) { $0 + $1.count }
        let total = rows.reduce(0) { $0 + $1.total }
        let split = Split(total: total)
        var xml = "<row r=\"1\" ht=\"26\" customHeight=\"1\">" + t.textCell("A1", title(month: month), style: 1) + "</row>"
        xml += "<row r=\"2\" ht=\"24\" customHeight=\"1\">"
            + headers.enumerated().map { t.textCell("\(t.letter($0.offset))2", $0.element, style: 2) }.joined()
            + "</row>"
        for (i, row) in rows.enumerated() {
            let r = i + 3
            xml += "<row r=\"\(r)\">"
                + "<c r=\"A\(r)\" s=\"3\"><v>\(i + 1)</v></c>"
                + "<c r=\"B\(r)\" s=\"4\"><v>\(row.count)</v></c>"
                + "<c r=\"C\(r)\" s=\"4\"><v>\(t.number(row.amount))</v></c>"
                + "<c r=\"D\(r)\" s=\"4\"><f>B\(r)*C\(r)</f><v>\(t.number(row.total))</v></c>" + t.textCell("E\(r)", edits.text(row, month: month), style: 9) + "</row>"
        }
        let last = rows.count + 2
        let tr = last + 1
        xml += "<row r=\"\(tr)\" ht=\"20\" customHeight=\"1\">"
            + "<c r=\"A\(tr)\" s=\"6\"/>"
            + "<c r=\"B\(tr)\" s=\"6\"><f>SUM(B3:B\(last))</f><v>\(count)</v></c>"
            + t.textCell("C\(tr)", "الإجمالي", style: 5)
            + "<c r=\"D\(tr)\" s=\"6\"><f>SUM(D3:D\(last))</f><v>\(t.number(total))</v></c><c r=\"E\(tr)\" s=\"6\"/></row>"
        // تفاصيل النسبة (بعد سطر فارغ).
        let h = tr + 2
        var merges = ["A1:E1", "A\(h):E\(h)", "A\(h + 1):D\(h + 1)"]
        xml += "<row r=\"\(h)\" ht=\"24\" customHeight=\"1\">" + t.textCell("A\(h)", "احتساب حصة الشركة", style: 2) + "<c r=\"C\(h)\" s=\"2\"/></row>"
        xml += "<row r=\"\(h + 1)\" ht=\"20\" customHeight=\"1\">" + t.textCell("A\(h + 1)", "البيان", style: 2) + t.textCell("E\(h + 1)", "المبلغ", style: 2) + "</row>"
        let first = h + 2
        let formulas = [
            ("D\(tr)", split.total),
            ("ROUND(E\(first)*\(fundRate),0)", split.fund),
            ("E\(first)-E\(first + 1)", split.afterFund),
            ("ROUND(E\(first + 2)*\(taxRate),0)", split.tax),
            ("E\(first + 2)-E\(first + 3)", split.company),
        ]
        for (i, (formula, value)) in formulas.enumerated() {
            let r = first + i
            merges.append("A\(r):D\(r)")
            xml += "<row r=\"\(r)\" ht=\"20\" customHeight=\"1\">" + t.textCell("A\(r)", splitLabels[i], style: i == 4 ? 8 : 7)
                + "<c r=\"E\(r)\" s=\"\(i == 4 ? 8 : 4)\"><f>\(formula)</f><v>\(t.number(value))</v></c></row>"
        }
        let leaveNote = edits.leaveNote(month: month, item: rows.first?.item ?? "")
        if !leaveNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let r = first + formulas.count
            xml += "<row r=\"\(r)\">" + t.textCell("E\(r)", leaveNote, style: 10) + "</row>"
        }
        let sheet = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>
        <sheetViews><sheetView rightToLeft="true" workbookViewId="0"/></sheetViews>
        <sheetFormatPr defaultRowHeight="20"/>
        <cols><col min="1" max="1" width="5" customWidth="1"/><col min="2" max="2" width="13" customWidth="1"/><col min="3" max="3" width="15" customWidth="1"/><col min="4" max="4" width="21" customWidth="1"/><col min="5" max="5" width="62" customWidth="1"/></cols>
        <sheetData>\(xml)</sheetData>
        <mergeCells count="\(merges.count)">\(merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined())</mergeCells>
        <printOptions horizontalCentered="1"/>
        <pageMargins left="0.5" right="0.5" top="0.6" bottom="2.5" header="0.3" footer="0.3"/>
        <pageSetup paperSize="9" orientation="portrait" fitToWidth="1" fitToHeight="0"/>
        </worksheet>
        """
        try XLSXWriter.package(worksheet: sheet, styles: styles(leaveSize: edits.leaveSize(month: month, item: rows.first?.item ?? "")), printTitles: nil, to: url)
    }

    private static func styles(leaveSize: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0"/></numFmts>
        <fonts count="4">
        <font><sz val="12"/><name val="Arial"/></font>
        <font><b/><sz val="13"/><name val="Arial"/></font>
        <font><b/><sz val="12"/><name val="Arial"/></font>
        <font><b/><sz val="\(leaveSize)"/><name val="Arial"/></font>
        </fonts>
        <fills count="5">
        <fill><patternFill patternType="none"/></fill>
        <fill><patternFill patternType="gray125"/></fill>
        <fill><patternFill patternType="solid"><fgColor rgb="FFE8EFEB"/><bgColor indexed="64"/></patternFill></fill>
        <fill><patternFill patternType="solid"><fgColor rgb="FFE5EEE8"/><bgColor indexed="64"/></patternFill></fill>
        <fill><patternFill patternType="solid"><fgColor rgb="FFF2F2F2"/><bgColor indexed="64"/></patternFill></fill>
        </fills>
        <borders count="2">
        <border><left/><right/><top/><bottom/><diagonal/></border>
        <border><left style="thin"><color rgb="FF000000"/></left><right style="thin"><color rgb="FF000000"/></right><top style="thin"><color rgb="FF000000"/></top><bottom style="thin"><color rgb="FF000000"/></bottom><diagonal/></border>
        </borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="11">
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
        <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
        <xf numFmtId="0" fontId="2" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
        <xf numFmtId="0" fontId="2" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
        <xf numFmtId="164" fontId="2" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
        <xf numFmtId="0" fontId="2" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
        <xf numFmtId="164" fontId="2" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
        <xf numFmtId="0" fontId="2" fillId="4" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center" readingOrder="2"/></xf>
        <xf numFmtId="164" fontId="2" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
        <xf numFmtId="0" fontId="2" fillId="0" borderId="1" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="right" vertical="center" wrapText="1" readingOrder="2"/></xf>
        <xf numFmtId="0" fontId="3" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="right" vertical="center" wrapText="1" readingOrder="2"/></xf>
        </cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """
    }

    // MARK: - PDF (A4 بالطول، أرقام هندية)

    static func writePDF(_ rows: [Row], month: String, to url: URL) throws {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let width = page.width - margin * 2
        let ratios: [CGFloat] = [4, 11, 13, 18, 54]
        let widths = ratios.map { $0 / ratios.reduce(0, +) * width }
        var xs: [CGFloat] = []
        var x = page.width - margin
        for w in widths { x -= w; xs.append(x) }
        let gray = UIColor(red: 0.91, green: 0.94, blue: 0.92, alpha: 1)
        let accent = UIColor(red: 0.89, green: 0.93, blue: 0.90, alpha: 1)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "ar_IQ@numbers=arab")
        func num(_ v: Double) -> String { formatter.string(from: NSNumber(value: v)) ?? String(v) }
        let count = rows.reduce(0) { $0 + $1.count }
        let total = rows.reduce(0) { $0 + $1.total }
        let split = Split(total: total)

        func draw(_ text: String, _ rect: CGRect, size: CGFloat = 12, align: NSTextAlignment = .center) {
            PDFText.draw(text, in: rect.insetBy(dx: 4, dy: 0), font: ReportFont.bold(size), align: align, wrap: true)
        }

        func drawFitted(_ text: String, _ rect: CGRect, size: CGFloat = 12) {
            let font = ReportFont.bold(size)
            let measured = (text as NSString).size(withAttributes: [.font: font]).width
            let fitted = min(size, size * (rect.width - 9) / max(measured, 1))
            PDFText.draw(text, in: rect.insetBy(dx: 4, dy: 0), font: ReportFont.bold(fitted), align: .center)
        }

        let edits = try FoodNoteEdits.current()
        let rowH: CGFloat = 21
        let limit = page.height - margin - 156 // 55 mm above the footer
        let noteFont = ReportFont.bold(12)
        func noteLines(_ text: String, fitting available: CGFloat, font: UIFont) -> [String] {
            let value = NSAttributedString(string: text, attributes: [.font: font,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): PDFText.rtl])
            let setter = CTTypesetterCreateWithAttributedString(value)
            var lines: [String] = [], start = 0
            while start < value.length {
                let length = max(1, CTTypesetterSuggestLineBreak(setter, start, Double(available)))
                lines.append((text as NSString).substring(with: NSRange(location: start, length: length)))
                start += length
            }
            return lines
        }
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        try renderer.writePDF(to: url) { context in
            let cg = context.cgContext
            let gridColor = UIColor(red: 82 / 255, green: 103 / 255, blue: 100 / 255, alpha: 1)
            func frame(_ rect: CGRect, fill: UIColor? = nil) {
                if let fill { fill.setFill(); cg.fill(rect) }
                gridColor.setStroke()
                cg.stroke(rect, width: 0.65)
            }
            var y = margin
            func rule(_ rect: CGRect) {
                UIColor(white: 0.64, alpha: 1).setFill()
                cg.fill(CGRect(x: rect.minX, y: rect.maxY - 0.6, width: rect.width, height: 0.6))
            }
            func newPage(table: Bool = true) {
                context.beginPage()
                let header = UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader
                draw(header, CGRect(x: page.midX, y: margin, width: width / 2, height: 20), align: .right)
                draw("قسم الحسابات", CGRect(x: page.midX, y: margin + 20, width: width / 2, height: 17), size: 10.5, align: .right)
                draw("شهر الكشف", CGRect(x: margin, y: margin, width: width / 2, height: 17), size: 10.5, align: .left)
                draw(ReportSheet.easternDigits(month), CGRect(x: margin, y: margin + 17, width: width / 2, height: 20), align: .left)
                rule(CGRect(x: margin, y: margin + 42, width: width, height: 1))
                draw("كشف عقد الإطعام", CGRect(x: margin, y: margin + 49, width: width, height: 42), size: 25, align: .right)
                draw("شركة عراق الجوال", CGRect(x: margin, y: margin + 92, width: width, height: 22), align: .right)
                y = margin + 120
                guard table else { return }
                draw("استقطاعات المشتركين", CGRect(x: margin, y: y, width: width, height: rowH), size: 15, align: .right)
                y += rowH
                for (c, t) in headers.enumerated() {
                    let r = CGRect(x: xs[c], y: y, width: widths[c], height: 30)
                    frame(r, fill: gray)
                    if c == 1 || c == 2 {
                        let halves = r.divided(atDistance: r.height / 2, from: .minYEdge)
                        let words = t.components(separatedBy: " ")
                        draw(words[0], halves.slice, size: 10.5)
                        draw(words[1], halves.remainder, size: 10.5)
                    } else {
                        draw(t, r, align: c == 4 ? .right : .center)
                    }
                }
                y += 30
            }
            func cell(_ c: Int, _ fill: UIColor? = nil, height: CGFloat? = nil) -> CGRect {
                let r = CGRect(x: xs[c], y: y, width: widths[c], height: height ?? rowH)
                frame(r, fill: fill)
                return r
            }
            newPage()
            for (i, row) in rows.enumerated() {
                let lines = noteLines(edits.text(row, month: month), fitting: widths[4] - 8, font: noteFont)
                var start = 0
                repeat {
                    if y + rowH > limit { newPage() }
                    let capacity = max(1, Int((limit - y - 4) / noteFont.lineHeight))
                    let end = min(lines.count, start + capacity)
                    let height = max(rowH, CGFloat(end - start) * noteFont.lineHeight + 4)
                    let values = [num(Double(i + 1)), num(Double(row.count)), num(row.amount), num(row.total)]
                    for c in values.indices {
                        let rect = cell(c, height: height)
                        if start == 0 { drawFitted(values[c], rect) }
                    }
                    let rect = cell(4, height: height).insetBy(dx: 4, dy: 2)
                    for (offset, line) in lines[start..<end].enumerated() {
                        PDFText.draw(line, in: CGRect(x: rect.minX, y: rect.minY + CGFloat(offset) * noteFont.lineHeight,
                                                     width: rect.width, height: noteFont.lineHeight), font: noteFont, align: .right)
                    }
                    y += height
                    start = end
                } while start < lines.count
            }
            if y + rowH > limit { newPage() }
            _ = cell(4, accent)
            let totalCaption = CGRect(x: xs[1], y: y, width: widths[0] + widths[1], height: rowH)
            frame(totalCaption, fill: accent)
            drawFitted("الإجمالي · " + num(Double(count)), totalCaption, size: 10)
            drawFitted("مجموع الاستقطاع", cell(2, accent), size: 10)
            drawFitted(num(total), cell(3, accent))
            y += rowH + 15
            let splitWidth = width
            let leaveNote = edits.leaveNote(month: month, item: rows.first?.item ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let leaveFont = ReportFont.bold(CGFloat(edits.leaveSize(month: month, item: rows.first?.item ?? "")))
            let footerLines = noteLines(leaveNote, fitting: splitWidth - 8, font: leaveFont)
            let firstLineHeight: CGFloat = footerLines.isEmpty ? 0 : 8 + leaveFont.lineHeight
            if y + rowH * 7 + firstLineHeight > limit { newPage(table: false) }
            let left = page.width - margin - splitWidth
            draw("احتساب حصة الشركة", CGRect(x: left, y: y, width: splitWidth, height: rowH), size: 15, align: .right)
            func splitRow(_ caption: String, _ value: String, fill: UIColor? = nil) {
                y += rowH
                let amount = CGRect(x: left, y: y, width: splitWidth * 0.38, height: rowH)
                let description = CGRect(x: amount.maxX, y: y, width: splitWidth - amount.width, height: rowH)
                frame(amount, fill: fill)
                frame(description, fill: fill)
                draw(caption, description, align: .right)
                draw(value, amount, align: .left)
            }
            splitRow("البيان", "المبلغ", fill: gray)
            for (i, value) in [split.total, split.fund, split.afterFund, split.tax, split.company].enumerated() {
                splitRow(splitLabels[i], num(value), fill: i == 4 ? accent : nil)
            }
            y += rowH + 8
            for line in footerLines {
                if y + leaveFont.lineHeight > limit { newPage(table: false) }
                PDFText.draw(line, in: CGRect(x: left + 4, y: y, width: splitWidth - 8, height: leaveFont.lineHeight),
                             font: leaveFont, align: .right)
                y += leaveFont.lineHeight
            }
        }
    }

    static func files(_ rows: [Row], month: String) async throws -> (excel: URL, pdf: URL) {
        try await PDFWork.run {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("report-export", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = fileName(month: month)
            let excel = folder.appendingPathComponent(name + ".xlsx")
            let pdf = folder.appendingPathComponent(name + ".pdf")
            try writeExcel(rows, month: month, to: excel)
            try writePDF(rows, month: month, to: pdf)
            try PDFDecor.apply(to: pdf)
            return (excel, pdf)
        }
    }
}

extension FoodContractReport.Row {
    func sheet(month: String) -> ReportSheet {
        let header = UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader
        return ReportSheet(header: header, title: "منتسبو عقد الإطعام · " + month + " · " + Money.format(amount) + " · العدد " + Num.format(count),
            columns: [.init(title: "ت", width: 5, kind: .serial), .init(title: "الاسم الكامل", width: 30, kind: .text),
                      .init(title: "محل العمل", width: 25, kind: .text), .init(title: "ملاحظات التسوية", width: 30, kind: .text),
                      .init(title: "مبلغ الاستقطاع", width: 14, kind: .amount)],
            rows: people.enumerated().map { [String($0.offset + 1), $0.element.name, $0.element.workplace, $0.element.note, ""] },
            amounts: people.map(\.amount), deductionList: true).fitted()
    }
}

/// ملخّص عقد الإطعام داخل صفحة البند.
struct FoodContractSection: View {
    let rows: [FoodContractReport.Row]

    let month: String
    @AppStorage(FoodNoteEdits.key) private var noteData: Data?

    var body: some View {
        let edits = try? FoodNoteEdits.read(noteData)
        let total = rows.reduce(0) { $0 + $1.total }
        let split = FoodContractReport.Split(total: total)
        Section {
            FoodAmountLink(rows: rows, month: month)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                GridRow {
                    Text(tr("المشتركون", "Subscribers")).bold()
                    Text(tr("المبلغ", "Amount")).bold()
                    Text(tr("المجموع", "Total")).bold()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                ForEach(rows) { row in
                    GridRow {
                        Text(Num.format(row.count)).monospacedDigit()
                        Text(Money.format(row.amount)).monospacedDigit()
                        Text(Money.format(row.total)).monospacedDigit().fontWeight(.semibold)
                    }
                    .font(.subheadline)
                    let note = edits?.text(row, month: month) ?? row.notes
                    if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary).gridCellColumns(3) }
                }
                Divider().gridCellColumns(3)
                GridRow {
                    Text(Num.format(rows.reduce(0) { $0 + $1.count })).bold().monospacedDigit()
                    Text(tr("الإجمالي", "Total")).bold()
                    Text(Money.format(total)).bold().monospacedDigit()
                }
                .font(.subheadline)
            }
            .padding(.vertical, 4)
        } header: {
            Text(tr("عقد الإطعام: حسب مبلغ الاستقطاع", "Food contract: by amount"))
        }
        Section(tr("تفاصيل النسبة", "Split")) {
            LabeledContent(tr("مجموع الاستقطاع", "Total deducted")) { Text(Money.format(split.total)).monospacedDigit() }
            LabeledContent(tr("حصة صندوق الشهداء ٣٪", "Martyrs fund 3%")) { Text(Money.format(split.fund)).monospacedDigit() }
            LabeledContent(tr("بعد حسم حصة الصندوق", "After fund share")) { Text(Money.format(split.afterFund)).monospacedDigit() }
            LabeledContent(tr("ضريبة ١٫٨٪", "Tax 1.8%")) { Text(Money.format(split.tax)).monospacedDigit() }
            LabeledContent(tr("شركة عراق الجوال", "Company")) { Text(Money.format(split.company)).monospacedDigit().bold() }
            let leaveNote = edits?.leaveNote(month: month, item: rows.first?.item ?? "") ?? FoodNoteEdits.defaultLeaveNote
            if !leaveNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let size = edits?.leaveSize(month: month, item: rows.first?.item ?? "") ?? FoodNoteEdits.defaultLeaveSize
                Text(leaveNote).font(.system(size: CGFloat(size), weight: .bold))
            }
        }
    }
}

struct FoodAmountLink: View {
    let rows: [FoodContractReport.Row]
    let month: String

    var body: some View {
        NavigationLink {
            List(rows) { row in
                NavigationLink {
                    FoodSubscriberList(row: row, month: month)
                } label: {
                    LabeledContent(Money.format(row.amount)) { Text("\(Num.format(row.count)) مشترك") }
                }
            }
            .navigationTitle(tr("مبالغ الاستقطاع", "Deduction amounts"))
        } label: {
            Label(tr("المنتسبون حسب مبلغ الاستقطاع", "Subscribers by deduction amount"), systemImage: "person.2")
        }
    }
}

private struct FoodSubscriberList: View {
    let row: FoodContractReport.Row
    let month: String

    private func file(_ format: ExportFormat) async throws -> URL {
        try await ReportFiles.table(name: "منتسبو عقد الإطعام - " + month + " - " + Money.format(row.amount), format: format) {
            row.sheet(month: month)
        }
    }

    var body: some View {
        List {
            Section {
                LabeledContent(tr("عدد المشتركين", "Subscribers"), value: Num.format(row.count))
                LabeledContent(tr("المجموع", "Total"), value: Money.format(row.total))
            } header: { Text(month) }
            Section {
                ForEach(row.people) { person in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(person.name) { Text(Money.format(person.amount)).monospacedDigit() }.personMenu(person.name, month: month)
                        if !person.workplace.isEmpty { Text(person.workplace).foregroundStyle(.secondary) }
                        if !person.note.isEmpty { Text(person.note).font(.footnote) }
                    }
                }
            }
        }
        .navigationTitle(Money.format(row.amount))
        .toolbar { ReportFileShareMenu(pdf: { try await file(.pdf) }, excel: { try await file(.excel) }) }
    }
}
