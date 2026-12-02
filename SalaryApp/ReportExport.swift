import SwiftUI
import UIKit
import CoreText
import ZIPFoundation

/// كشف قابل للتصدير بشكل النموذج المعتمد:
/// رأس (اسم الجهة) ← شريط أزرق بعنوان الكشف ← رؤوس الأعمدة ← الصفوف ← سطر المجموع.
nonisolated struct ReportSheet: Sendable {
    enum Kind: Sendable { case serial, text, amount }

    struct Column: Sendable {
        let title: String
        /// عرض العمود بوحدات Excel (عدد الحروف تقريباً)، ويُستخدم نسبياً في PDF.
        let width: Double
        let kind: Kind
    }

    let header: String
    let title: String
    let columns: [Column]
    /// قيم الصفوف نصوصاً، وعمود المبلغ رقماً في `amounts`.
    let rows: [[String]]
    let amounts: [Double]
    /// سطر "المجموع" في آخر الجدول (يُخفى في جداول الخلاصة التي لا معنى لجمع أرقامها).
    var showTotal = true
    /// كشف الجهة المفردة يبقى A4 عمودياً مهما طال الاسم أو رقم الإضبارة.
    var entityDeduction = false
    /// تنسيق قوائم الاستقطاعات فقط؛ لا يغيّر كشوف الرواتب والخلاصات الأخرى.
    var deductionList = false
    /// Numeric source for additional currency columns displayed as formatted text in a PDF.
    var workbookNumbers: [Int: [Double?]] = [:]
    var wholeDinarWorkbookNumbers = false
    var total: Double { amounts.reduce(0, +) }
    var amountColumn: Int { columns.firstIndex { $0.kind == .amount } ?? 0 }
    /// A4 بالعرض إذا كان مجموع عرض الأعمدة أكبر مما تتسعه الصفحة بالطول.
    var landscape: Bool { !entityDeduction && columns.reduce(0) { $0 + $1.width } > 96 }

    /// عرض كل عمود بحسب أطول قيمة فيه (مع حد أدنى وأعلى).
    func fitted() -> ReportSheet {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        formatter.maximumFractionDigits = 15
        var maxAmount = formatter.string(from: NSNumber(value: total))?.count ?? 8
        for amount in amounts {
            maxAmount = max(maxAmount, formatter.string(from: NSNumber(value: amount))?.count ?? 0)
        }
        let fittedColumns = columns.enumerated().map { c, column -> Column in
            let longest: Int
            switch column.kind {
            case .serial: longest = String(rows.count).count
            case .amount: longest = maxAmount
            case .text: longest = rows.reduce(0) { max($0, $1[c].count) }
            }
            // الأرقام بخط عريض تحتاج مساحة أكبر (حتى لا يظهر المجموع ##### في Excel).
            let factor = column.kind == .text ? (deductionList ? 1.15 : 1.08) : 1.3
            // نفس مساحة النص التي يقيسها ارتفاع الصف؛ لا نحسب التفافاً وهمياً للحقل القصير.
            let padding: Double = deductionList && column.kind == .text ? 5 : 3
            let width = min(48, max(Double(column.title.count) + 2, Double(longest) * factor + padding, column.kind == .serial ? 5 : 8))
            return Column(title: column.title, width: width.rounded(deductionList ? .up : .toNearestOrAwayFromZero), kind: column.kind)
        }
        return ReportSheet(header: header, title: title, columns: fittedColumns, rows: rows, amounts: amounts, showTotal: showTotal, entityDeduction: entityDeduction, deductionList: deductionList, workbookNumbers: workbookNumbers, wholeDinarWorkbookNumbers: wholeDinarWorkbookNumbers)
    }

    /// "ايلول 2026" ← "ايلول ٢٠٢٦" كما في النموذج.
    static func easternDigits(_ text: String) -> String {
        String(text.map { c in
            guard let d = c.wholeNumberValue, c.isASCII else { return c }
            return Character(UnicodeScalar(UInt32(0x0660 + d))!)
        })
    }

    static var defaultHeader: String { "قيادة شرطة محافظة الانبار" }
    static let headerKey = "reportHeader"

    /// من مجموعة تقرير وصفوفها.
    static func make(group: ReportGroup, rows: [ReportRow]) -> ReportSheet {
        build(group: group, rows: rows).fitted()
    }

    private static func build(group: ReportGroup, rows: [ReportRow]) -> ReportSheet {
        let header = UserDefaults.standard.string(forKey: headerKey) ?? defaultHeader
        let month = easternDigits(group.month)
        switch group.kind {
        case .deductions:
            // لا نحذف الجهة إذا تضمن الكشف أكثر من فرع؛ يظل كل مصدر واضحاً.
            let singleEntity = !group.byEntity && rows.allSatisfy { $0.entity.isEmpty || $0.entity == group.title }
            let columns: [Column] = [
                Column(title: "ت", width: 5, kind: .serial),
                Column(title: "الرتبة", width: 11, kind: .text),
                Column(title: "الاسم الكامل", width: 34, kind: .text),
                Column(title: "المبلغ", width: 14, kind: .amount),
            ] + (!singleEntity ? [Column(title: "جهة التنفيذ", width: 28, kind: .text)] : []) + [
                Column(title: "رقم وتاريخ الاضبارة", width: 32, kind: .text),
            ]
            return ReportSheet(
                header: header, title: "قائمة الاستقطاعات لـ شهر \(month) - \(group.title)", columns: columns,
                rows: rows.enumerated().map { i, r in
                    [String(i + 1), r.rank, r.name, ""] + (!singleEntity ? [r.entity.isEmpty ? group.title : r.entity] : []) + [r.note]
                }, amounts: rows.map(\.amount), entityDeduction: singleEntity, deductionList: true
            )
        case .payroll:
            return ReportSheet(
                header: header,
                title: "قائمة \(group.title) لـ شهر \(month)",
                columns: [
                    Column(title: "ت", width: 5, kind: .serial),
                    Column(title: "الرتبة", width: 11, kind: .text),
                    Column(title: "الاسم الكامل", width: 34, kind: .text),
                    Column(title: "المبلغ", width: 14, kind: .amount),
                    Column(title: "محل العمل", width: 36, kind: .text),
                ],
                rows: rows.enumerated().map { i, r in [String(i + 1), r.rank, r.name, "", r.workplace] },
                amounts: rows.map(\.amount)
            )
        }
    }

    /// اسم ملف قائمة الأسماء (يختلف عن أسماء الكشوف الخاصة حتى لا يكتب أحدهما فوق الآخر).
    static func fileName(for group: ReportGroup) -> String {
        "قائمة \(group.title) - \(group.month)"
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
    }
}

// MARK: - Excel

nonisolated enum XLSXWriter {
    /// يكتب ملف xlsx بالتنسيق (اتجاه من اليمين، ألوان، حدود، دمج، معادلة المجموع).
    static func write(_ sheet: ReportSheet, to url: URL) throws {
        try validate(sheet)
        try package(worksheet: worksheet(sheet), styles: styles, printTitles: "$1:$3", to: url)
    }

    /// ملف بعدة كشوف بالشكل المعتمد: كل كشف في ورقة باسمه، ورأس الكشف يتكرر عند الطباعة.
    static func writeWorkbook(_ sheets: [(name: String, sheet: ReportSheet)], to url: URL) throws {
        for (_, sheet) in sheets { try validate(sheet) }
        try package(sheets: sheets.map { ($0.name, worksheet($0.sheet)) }, styles: styles, printTitles: "$1:$3", to: url)
    }

    /// لا ننشئ مصنفاً مبتوراً أو أرقاماً لا يمكن لـ Excel تمثيلها بالدقة المعتادة.
    static func validate(_ sheet: ReportSheet) throws {
        let limit = 999_999_999_999_999.0
        let validExtraColumns = sheet.workbookNumbers.allSatisfy { column, values in
            sheet.columns.indices.contains(column) && values.count == sheet.rows.count &&
                values.allSatisfy { value in value.map { $0.isFinite && abs($0) <= limit } ?? true }
        }
        guard validExtraColumns,
              !sheet.columns.isEmpty, sheet.columns.count <= 16_384, sheet.rows.count <= 1_048_572,
              sheet.rows.count == sheet.amounts.count, sheet.rows.allSatisfy({ $0.count == sheet.columns.count }),
              sheet.columns.allSatisfy({ $0.width.isFinite && $0.width > 0 }),
              sheet.amounts.allSatisfy({ $0.isFinite && abs($0) <= limit }),
              (!sheet.showTotal && !sheet.workbookNumbers.isEmpty) || (sheet.total.isFinite && abs(sheet.total) <= limit && sheet.amounts.reduce(0, { $0 + abs($1) }) <= limit),
              sheet.rows.allSatisfy({ row in row.allSatisfy({ $0.utf16.count <= 32_767 }) && rowHeight(row, columns: sheet.columns, compact: sheet.deductionList) <= 409 }) else {
            throw NSError(domain: "XLSXWriter", code: 1, userInfo: [NSLocalizedDescriptionKey: tr("تعذّر إنشاء Excel كاملاً: راجع المبالغ أو طول أحد الصفوف قبل التصدير.", "Could not create a complete Excel report. Check amounts and row lengths before exporting.")])
        }
    }

    /// ملف بعدة أوراق (اسم الورقة، محتواها).
    static func package(sheets: [(name: String, xml: String)], styles: String, printTitles: String? = nil, to url: URL) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("xlsx-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let overrides = sheets.indices.map { "<Override PartName=\"/xl/worksheets/sheet\($0 + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined()
        let types = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        \(overrides)
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        </Types>
        """
        let definedNames = printTitles.map { titles in
            "<definedNames>" + sheets.enumerated().map { i, sheet in
                "<definedName name=\"_xlnm.Print_Titles\" localSheetId=\"\(i)\">'\(esc(sheet.name.replacingOccurrences(of: "'", with: "''")))'!\(titles)</definedName>"
            }.joined() + "</definedNames>"
        } ?? ""
        let book = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <bookViews><workbookView/></bookViews>
        <sheets>\(sheets.enumerated().map { "<sheet name=\"\(esc($0.element.name))\" sheetId=\"\($0.offset + 1)\" r:id=\"rId\($0.offset + 1)\"/>" }.joined())</sheets>
        \(definedNames)
        </workbook>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \(sheets.indices.map { "<Relationship Id=\"rId\($0 + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0 + 1).xml\"/>" }.joined())
        <Relationship Id="rId\(sheets.count + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
        </Relationships>
        """
        var files: [String: String] = [
            "[Content_Types].xml": types,
            "_rels/.rels": rootRels,
            "xl/workbook.xml": book,
            "xl/_rels/workbook.xml.rels": rels,
            "xl/styles.xml": styles,
        ]
        for (i, sheet) in sheets.enumerated() { files["xl/worksheets/sheet\(i + 1).xml"] = sheet.xml }
        for (path, text) in files {
            let file = root.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try? fm.removeItem(at: url)
        let archive = try Archive(url: url, accessMode: .create)
        for path in files.keys.sorted(by: { $0 == "[Content_Types].xml" ? true : ($1 == "[Content_Types].xml" ? false : $0 < $1) }) {
            try archive.addEntry(with: path, relativeTo: root, compressionMethod: .deflate)
        }
    }

    /// يجمع أجزاء ملف xlsx (ورقة واحدة) ويضغطها.
    static func package(worksheet: String, styles: String, printTitles: String?, to url: URL) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("xlsx-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let names = printTitles.map { "<definedNames><definedName name=\"_xlnm.Print_Titles\" localSheetId=\"0\">'الكشف'!\($0)</definedName></definedNames>" } ?? ""
        let files: [String: String] = [
            "[Content_Types].xml": contentTypes,
            "_rels/.rels": rootRels,
            "xl/workbook.xml": workbook.replacingOccurrences(of: "<!--names-->", with: names),
            "xl/_rels/workbook.xml.rels": workbookRels,
            "xl/styles.xml": styles,
            "xl/worksheets/sheet1.xml": worksheet,
        ]
        for (path, text) in files {
            let file = root.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try? fm.removeItem(at: url)
        let archive = try Archive(url: url, accessMode: .create)
        for path in files.keys.sorted(by: { $0 == "[Content_Types].xml" ? true : ($1 == "[Content_Types].xml" ? false : $0 < $1) }) {
            try archive.addEntry(with: path, relativeTo: root, compressionMethod: .deflate)
        }
    }

    static func letter(_ index: Int) -> String {
        var n = index + 1
        var s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(UnicodeScalar(65 + r)!) + s
            n = (n - 1) / 26
        }
        return s
    }

    static func esc(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .filter { $0 == "\n" || $0 == "\t" || !($0.asciiValue.map { $0 < 32 } ?? false) }
    }

    static func textCell(_ ref: String, _ text: String, style: Int) -> String {
        "<c r=\"\(ref)\" s=\"\(style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(esc(text))</t></is></c>"
    }

    static func number(_ value: Double) -> String {
        if let integer = Int64(exactly: value) { return String(integer) }
        return String(value)
    }

    static func rowHeight(_ row: [String], columns: [ReportSheet.Column], compact: Bool = false) -> Int {
        let lineCount = columns.enumerated().filter { $0.element.kind == .text }.map { index, column in
            let width = max(1, column.width - 5)
            return row[index].split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { count, part in
                count + max(1, Int(ceil(Double(part.count) * 1.15 / width)))
            }
        }.max() ?? 1
        return max(compact ? 20 : 24, lineCount * 16 + (compact ? 4 : 6))
    }

    static func worksheet(_ sheet: ReportSheet) -> String {
        let last = letter(sheet.columns.count - 1)
        var rows = ""
        // 1: اسم الجهة، 2: عنوان الكشف، 3: رؤوس الأعمدة
        rows += "<row r=\"1\" ht=\"24\" customHeight=\"1\">" + textCell("A1", sheet.header, style: 1) + "</row>"
        rows += "<row r=\"2\" ht=\"30\" customHeight=\"1\">" + textCell("A2", sheet.title, style: 2)
            + (1..<sheet.columns.count).map { "<c r=\"\(letter($0))2\" s=\"2\"/>" }.joined() + "</row>"
        rows += "<row r=\"3\" ht=\"22\" customHeight=\"1\">"
            + sheet.columns.enumerated().map { textCell("\(letter($0.offset))3", $0.element.title, style: 3) }.joined() + "</row>"
        for (i, values) in sheet.rows.enumerated() {
            let r = i + 4
            var cells = ""
            for (c, column) in sheet.columns.enumerated() {
                let ref = "\(letter(c))\(r)"
                switch column.kind {
                case .serial: cells += "<c r=\"\(ref)\" s=\"\(i.isMultiple(of: 2) ? 5 : 12)\"><v>\(i + 1)</v></c>"
                case .amount:
                    let style = sheet.deductionList ? (i.isMultiple(of: 2) ? 16 : 17) : (i.isMultiple(of: 2) ? 6 : 13)
                    cells += "<c r=\"\(ref)\" s=\"\(style)\"><v>\(number(sheet.amounts[i]))</v></c>"
                case .text:
                    if let value = sheet.workbookNumbers[c]?[i] {
                        let style = sheet.wholeDinarWorkbookNumbers ? (i.isMultiple(of: 2) ? 18 : 19) : (i.isMultiple(of: 2) ? 6 : 13)
                        cells += "<c r=\"\(ref)\" s=\"\(style)\"><v>\(number(value))</v></c>"
                        continue
                    }
                    let nameColumn = column.title.contains("الاسم") || column.title.hasPrefix("اسم")
                    let boldColumn = nameColumn || (sheet.deductionList && ["الرتبة", "رقم وتاريخ الاضبارة"].contains(column.title))
                    let style = i.isMultiple(of: 2) ? (boldColumn ? 11 : 10) : (boldColumn ? 15 : 14)
                    cells += textCell(ref, values[c], style: style)
                }
            }
            let height = rowHeight(values, columns: sheet.columns, compact: sheet.deductionList)
            rows += "<row r=\"\(r)\" ht=\"\(height)\" customHeight=\"1\">\(cells)</row>"
        }
        // سطر المجموع: "المجموع" في الأعمدة قبل المبلغ، والمبلغ بمعادلة SUM.
        let totalRow = sheet.rows.count + 4
        let amountCol = sheet.amountColumn
        var totalCells = ""
        for c in 0..<sheet.columns.count {
            let ref = "\(letter(c))\(totalRow)"
            if c == 0 {
                totalCells += textCell(ref, "المجموع", style: 7)
            } else if c == amountCol {
                let col = letter(amountCol)
                let formula = sheet.rows.isEmpty ? "0" : "SUM(\(col)4:\(col)\(totalRow - 1))"
                totalCells += "<c r=\"\(ref)\" s=\"8\"><f>\(formula)</f><v>\(number(sheet.total))</v></c>"
            } else {
                totalCells += "<c r=\"\(ref)\" s=\"\(c < amountCol ? 7 : 9)\"/>"
            }
        }
        if sheet.showTotal { rows += "<row r=\"\(totalRow)\" ht=\"22\" customHeight=\"1\">\(totalCells)</row>" }

        var merges = ["A1:\(last)1", "A2:\(last)2"]
        if sheet.showTotal, amountCol > 1 { merges.append("A\(totalRow):\(letter(amountCol - 1))\(totalRow)") }
        let cols = sheet.columns.enumerated().map { "<col min=\"\($0.offset + 1)\" max=\"\($0.offset + 1)\" width=\"\($0.element.width)\" customWidth=\"1\"/>" }.joined()

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>
        <sheetViews><sheetView rightToLeft="true" workbookViewId="0"><pane ySplit="3" topLeftCell="A4" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A4" sqref="A4"/></sheetView></sheetViews>
        <sheetFormatPr defaultRowHeight="20"/>
        <cols>\(cols)</cols>
        <sheetData>\(rows)</sheetData>
        <mergeCells count="\(merges.count)">\(merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined())</mergeCells>
        <printOptions horizontalCentered="1"/>
        <pageMargins left="0.4" right="0.4" top="0.5" bottom="0.5" header="0.3" footer="0.3"/>
        <pageSetup paperSize="9" orientation="\(sheet.landscape ? "landscape" : "portrait")" fitToWidth="1" fitToHeight="0"/>
        </worksheet>
        """
    }

    static let styles = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
    <numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.###############"/></numFmts>
    <fonts count="7">
    <font><sz val="11"/><name val="Arial"/></font>
    <font><b/><sz val="14"/><name val="Arial"/></font>
    <font><b/><sz val="15"/><color rgb="FFFFFFFF"/><name val="Arial"/></font>
    <font><b/><sz val="11"/><name val="Arial"/></font>
    <font><b/><sz val="11"/><name val="Arial"/></font>
    <font><sz val="10.5"/><name val="Arial"/></font>
    <font><b/><sz val="11.5"/><name val="Arial"/></font>
    </fonts>
    <fills count="5">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF1F4E79"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFDDEBF7"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFF3F7FB"/><bgColor indexed="64"/></patternFill></fill>
    </fills>
    <borders count="2">
    <border><left/><right/><top/><bottom/><diagonal/></border>
    <border><left style="thin"><color rgb="FF9BB7D4"/></left><right style="thin"><color rgb="FF9BB7D4"/></right><top style="thin"><color rgb="FF9BB7D4"/></top><bottom style="thin"><color rgb="FF9BB7D4"/></bottom><diagonal/></border>
    </borders>
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    <cellXfs count="20">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
    <xf numFmtId="0" fontId="2" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
    <xf numFmtId="0" fontId="3" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center" readingOrder="2"/></xf>
    <xf numFmtId="0" fontId="3" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="164" fontId="4" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="0" fontId="3" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
    <xf numFmtId="164" fontId="6" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0" applyFill="1" applyBorder="1"/>
    <xf numFmtId="0" fontId="5" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center" readingOrder="2" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="6" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center" readingOrder="2" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="3" fillId="4" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="164" fontId="4" fillId="4" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="0" fontId="5" fillId="4" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center" readingOrder="2" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="6" fillId="4" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center" readingOrder="2" wrapText="1"/></xf>
    <xf numFmtId="164" fontId="6" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="164" fontId="6" fillId="4" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="3" fontId="4" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="3" fontId="4" fillId="4" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    </cellXfs>
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
    </styleSheet>
    """

    private static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
    <Default Extension="xml" ContentType="application/xml"/>
    <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
    <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
    <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
    </Types>
    """

    static let rootRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
    </Relationships>
    """

    private static let workbook = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
    <bookViews><workbookView/></bookViews>
    <sheets><sheet name="الكشف" sheetId="1" r:id="rId1"/></sheets>
    <!--names-->
    </workbook>
    """

    private static let workbookRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
    </Relationships>
    """
}

// MARK: - PDF

nonisolated enum PDFReportWriter {
    /// A4 بالطول أو بالعرض بحسب عرض الأعمدة، يتكرر العنوان ورؤوس الأعمدة في كل صفحة،
    /// والمجموع في آخر صفحة، ورقم الصفحة في الأسفل.
    static func write(_ sheet: ReportSheet, to url: URL) throws {
        try write([sheet], to: url)
    }

    /// عدة كشوف في ملف واحد: كل كشف يبدأ بصفحة جديدة برأسه ومجموعه (PDF مجمّع).
    static func write(_ sheets: [ReportSheet], to url: URL) throws {
        // نتحقق من اتساع كل صف قبل إنشاء الملف، فلا يُشارك كشف مبتور.
        let layouts = try sheets.map { try EntityDeductionPDF.prepare($0) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: url) { context in
            for (index, sheet) in sheets.enumerated() {
                EntityDeductionPDF.render(sheet, layout: layouts[index], in: context)
            }
        }
    }

    /// عرض الأعمدة بالنسبة، مع ضمان أن التسلسل والمبالغ (ومنها المجموع) تظهر كاملة بلا "...":
    /// يُقاس أطول رقم بخطه الفعلي، والباقي يُوزّع على أعمدة النص.
    static func columnWidths(_ sheet: ReportSheet, tableWidth: CGFloat) -> [CGFloat] {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        formatter.maximumFractionDigits = 2
        func measure(_ text: String, _ size: CGFloat) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: ReportFont.bold(size)]).width)
        }
        let totalWidth = sheet.columns.reduce(0) { $0 + $1.width }
        var widths = sheet.columns.map { CGFloat($0.width / totalWidth) * tableWidth }
        var fixed = Set<Int>()
        for (c, column) in sheet.columns.enumerated() {
            let need: CGFloat
            switch column.kind {
            case .serial:
                need = max(measure(String(max(sheet.rows.count, 1)), 10), measure(column.title, 10.5)) + 14
            case .amount:
                let largest = max(abs(sheet.total), sheet.amounts.map(abs).max() ?? 0)
                let size: CGFloat = sheet.deductionList ? 11.5 : 11
                need = max(measure(formatter.string(from: NSNumber(value: largest)) ?? "", size),
                           measure(formatter.string(from: NSNumber(value: sheet.total)) ?? "", size),
                           measure(column.title, 10.5)) + 16
            case .text:
                continue
            }
            if need > widths[c] { widths[c] = need; fixed.insert(c) }
        }
        // ما زاد على عرض الجدول يُؤخذ من أعمدة النص بنسبتها.
        let excess = widths.reduce(0, +) - tableWidth
        let flexible = widths.indices.filter { !fixed.contains($0) && sheet.columns[$0].kind == .text }
        let flexibleTotal = flexible.reduce(CGFloat(0)) { $0 + widths[$1] }
        if excess > 0, flexibleTotal > excess {
            for i in flexible { widths[i] -= excess * widths[i] / flexibleTotal }
        }
        return widths
    }


}

// MARK: - نافذة التصدير

struct ReportExportSheet: View {
    let group: ReportGroup
    let rows: [ReportRow]
    /// صندوق الشهداء: كشف حسب الفئة بشكله المعتمد.
    var fundRows: [FundReport.Row]? = nil
    /// شركة عراق الجوال: كشف عقد الإطعام.
    var foodRows: [FoodContractReport.Row]? = nil
    /// الرعاية الصحية: ورقتا المشتركين وغير المشتركين.
    var healthLists: HealthCareReport.Lists? = nil
    @State private var healthFiles: (excel: URL, pdf: URL)?
    @State private var fundFiles: (excel: URL, pdf: URL)?
    @State private var foodFiles: (excel: URL, pdf: URL)?
    @Environment(\.dismiss) private var dismiss
    @State private var excel: URL?
    @State private var pdf: URL?
    @State private var failed: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.title).font(.headline)
                        Text(tr("\(group.month) · \(Num.format(rows.count)) موظف · المجموع \(Money.format(group.total))",
                                "\(group.month) · \(rows.count) employees · total \(Money.format(group.total))"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let healthLists {
                    Section {
                        if let healthFiles {
                            Button { ActivityShare.present([healthFiles.excel]) } label: {
                                Label(tr("Excel (ورقتان)", "Excel (two sheets)"), systemImage: ReportSymbols.excel)
                            }
                            Button { ActivityShare.present([healthFiles.pdf]) } label: {
                                Label("PDF", systemImage: ReportSymbols.pdf)
                            }
                        } else {
                            ProgressView()
                        }
                    } header: {
                        Text(tr("اشتراكات الرعاية الصحية", "Health care subscriptions"))
                    } footer: {
                        Text(tr("المشتركون (\(Num.format(healthLists.subscribers.count))) مع عدد أفراد الأسرة، وغير المشتركين (\(Num.format(healthLists.others.count))).",
                                "Subscribers (\(healthLists.subscribers.count)) with family size, and non-subscribers (\(healthLists.others.count))."))
                    }
                }
                if foodRows != nil {
                    Section {
                        if let foodFiles {
                            Button { ActivityShare.present([foodFiles.excel]) } label: {
                                Label(tr("Excel (عقد الإطعام)", "Excel (food contract)"), systemImage: ReportSymbols.excel)
                            }
                            Button { ActivityShare.present([foodFiles.pdf]) } label: {
                                Label(tr("PDF (عقد الإطعام)", "PDF (food contract)"), systemImage: ReportSymbols.pdf)
                            }
                        } else {
                            ProgressView()
                        }
                    } header: {
                        Text(tr("كشف عقد الإطعام", "Food contract"))
                    } footer: {
                        Text(tr("المشتركون حسب مبلغ الاستقطاع، وتفاصيل النسبة (صندوق الشهداء ٣٪، ضريبة ١٫٨٪، حصة الشركة).",
                                "Subscribers by amount, and the split (martyrs fund 3%, tax 1.8%, company share)."))
                    }
                }
                if fundRows != nil {
                    Section {
                        if let fundFiles {
                            Button { ActivityShare.present([fundFiles.excel]) } label: {
                                Label(tr("Excel (حسب الفئة)", "Excel (by category)"), systemImage: ReportSymbols.excel)
                            }
                            Button { ActivityShare.present([fundFiles.pdf]) } label: {
                                Label(tr("PDF (حسب الفئة)", "PDF (by category)"), systemImage: ReportSymbols.pdf)
                            }
                        } else {
                            ProgressView()
                        }
                    } header: {
                        Text(tr("كشف صندوق الشهداء", "Martyrs fund summary"))
                    } footer: {
                        Text(tr("ضباط، موظفين، مراتب، عقود: العدد والمقرر والمجموع.", "Officers, staff, ranks, contracts: count, rate and total."))
                    }
                }
                Section {
                    if let excel, let pdf {
                        Button { ActivityShare.present([excel]) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Excel").font(.body.weight(.semibold))
                                    Text(tr("جدول بالتنسيق ومعادلة المجموع", "Formatted table with a SUM formula")).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: ReportSymbols.excel).foregroundStyle(.green)
                            }
                        }
                        .accessibilityIdentifier("reportListExcel")
                        Button { ActivityShare.present([pdf]) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("PDF").font(.body.weight(.semibold))
                                    Text(tr("كشف جاهز للطباعة بحجم A4", "Print-ready A4 list")).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: ReportSymbols.pdf).foregroundStyle(.red)
                            }
                        }
                        .accessibilityIdentifier("reportListPDF")
                    } else if let failed {
                        Text(failed).foregroundStyle(.red)
                    } else {
                        HStack {
                            ProgressView()
                            Text(tr("جارٍ تجهيز الملفات…", "Preparing files…")).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(fundRows != nil || foodRows != nil || healthLists != nil ? tr("قائمة الأسماء", "Name list") : tr("الصيغة", "Format"))
                }
            }
            .navigationTitle(tr("تصدير الكشف", "Export list"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("إغلاق", "Close"), systemImage: "xmark") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
        .presentationDetents([.medium, .large])
        .task {
            do {
                let files = try await ReportFiles.make(group: group, rows: rows)
                excel = files.excel
                pdf = files.pdf
                if let fundRows {
                    fundFiles = try await FundReport.files(fundRows, month: group.month)
                }
                if let foodRows {
                    foodFiles = try await FoodContractReport.files(foodRows, month: group.month)
                }
                if let healthLists {
                    healthFiles = try await HealthCareReport.files(healthLists, month: group.month)
                }
            } catch {
                failed = error.localizedDescription
            }
        }
    }
}

enum ReportFiles {
    /// المعاينة تحتاج PDF فقط؛ لا نجهّز Excel أو الكشوف غير المعروضة.
    static func preview(group: ReportGroup, rows: [ReportRow], fundRows: [FundReport.Row]? = nil,
                        foodRows: [FoodContractReport.Row]? = nil, healthLists: HealthCareReport.Lists? = nil) async throws -> URL {
        try await PDFWork.run {
            let started = Date()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("report-preview", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(UUID().uuidString + ".pdf")
            if let fundRows { try FundReport.writePDF(fundRows, month: group.month, to: url) }
            else if let foodRows { try FoodContractReport.writePDF(foodRows, month: group.month, to: url) }
            else if let healthLists { try HealthCareReport.writePDF(healthLists, month: group.month, to: url) }
            else { try PDFReportWriter.write(ReportSheet.make(group: group, rows: rows), to: url) }
            try PDFDecor.apply(to: url)
            PerfLog.record("reportPreview", since: started)
            return url
        }
    }

    /// يكتب الملفين في tmp/report-export (في الخلفية).
    static func make(group: ReportGroup, rows: [ReportRow]) async throws -> (excel: URL, pdf: URL) {
        let name = ReportSheet.fileName(for: group)
        return try await PDFWork.run {
            // تجهيز الصفوف وقياس أعمدتها جزء من العمل الثقيل أيضاً.
            let sheet = ReportSheet.make(group: group, rows: rows)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("report-export", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let excel = folder.appendingPathComponent(name + ".xlsx")
            let pdf = folder.appendingPathComponent(name + ".pdf")
            try XLSXWriter.write(sheet, to: excel)
            try PDFReportWriter.write(sheet, to: pdf)
            try PDFDecor.apply(to: pdf)
            return (excel, pdf)
        }
    }
}
