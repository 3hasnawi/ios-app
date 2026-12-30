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
    var accountZeroLayout = false
    /// كشف الجهة المفردة يبقى A4 عمودياً مهما طال الاسم أو رقم الإضبارة.
    var entityDeduction = false
    var fitMonthlyTrustRows = false
    /// تنسيق الجدول المحاسبي المدمج للكشوف التي تطلبه.
    var auditLayout = false
    var deductionList = false
    var highlightLastRow = false
    // قد يتكوّن كشف المصرف والخلاصة من أربعة أعمدة، لكن الخلاصة وحدها تجمع العدد.
    var executionSummary = false
    var executionHeading: (title: String, month: String, count: Int)?
    /// Numeric source for additional currency columns displayed as formatted text in a PDF.
    var workbookNumbers: [Int: [Double?]] = [:]
    var wholeDinarWorkbookNumbers = false
    var contractRoster = false
    var contractStatistics = false
    var comparisonYears:[Int] = []
    var workbookMergedRanges: [String] = []
    // صفوف ملخص دفعة الإعادة لا تدخل في مجموع المنتسبين.
    var refundBankCount = 0
    var bankComparison = false
    var refundHeadings: [String] { ["ت", "ملخص المصارف", "المبلغ", "عدد المنتسبين", "SWIFT"] }
    func refundDivider(_ index: Int) -> Bool { refundBankCount > 0 && index == refundBankCount }
    func serialNumber(_ index: Int) -> Int {
        refundBankCount > 0 && index > refundBankCount ? index - refundBankCount : index + 1
    }
    var total: Double { amounts.reduce(0, +) }
    var amountColumn: Int { columns.firstIndex { $0.kind == .amount } ?? 0 }
    /// A4 بالعرض إذا كان مجموع عرض الأعمدة أكبر مما تتسعه الصفحة بالطول.
    var landscape: Bool { if refundBankCount > 0 { return false }; return contractStatistics || (!entityDeduction && columns.reduce(0) { $0 + $1.width } > 96) }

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
        return ReportSheet(header: header, title: title, columns: fittedColumns, rows: rows, amounts: amounts, showTotal: showTotal, entityDeduction: entityDeduction, fitMonthlyTrustRows: fitMonthlyTrustRows, auditLayout: auditLayout, deductionList: deductionList, highlightLastRow: highlightLastRow, executionSummary: executionSummary, executionHeading: executionHeading, workbookNumbers: workbookNumbers, wholeDinarWorkbookNumbers: wholeDinarWorkbookNumbers, contractRoster: contractRoster, contractStatistics: contractStatistics, comparisonYears: comparisonYears, workbookMergedRanges: workbookMergedRanges, refundBankCount: refundBankCount, bankComparison: bankComparison)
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
        var sheet = build(group: group, rows: rows).fitted()
        if group.kind == .deductions {
            sheet.executionHeading = ("قائمة استقطاعات " + group.title, easternDigits(group.month), rows.count)
        }
        return sheet
    }

    private static func build(group: ReportGroup, rows: [ReportRow]) -> ReportSheet {
        let header = UserDefaults.standard.string(forKey: headerKey) ?? defaultHeader
        let month = easternDigits(group.month)
        switch group.kind {
        case .deductions:
            // لا نحذف الجهة إذا تضمن الكشف أكثر من فرع؛ يظل كل مصدر واضحاً.
            let singleEntity = !group.byEntity && rows.allSatisfy { $0.entity.isEmpty || $0.entity == group.title }
            // نصنّف كل جهة مرة واحدة حتى لو تكررت في آلاف القيود.
            let agencies: Set<String> = singleEntity ? [group.title] : Set(rows.lazy.map { $0.entity.isEmpty ? group.title : $0.entity })
            let directorates = agencies.filter { EntityCategory.of($0) == .directorates }
            let showReference = !directorates.isEmpty
            var columns: [Column] = [
                Column(title: "ت", width: 5, kind: .serial),
                Column(title: "الرتبة", width: 11, kind: .text),
                Column(title: "الاسم الكامل", width: 34, kind: .text),
                Column(title: "المبلغ", width: 14, kind: .amount),
            ]
            if !singleEntity { columns.append(Column(title: "جهة التنفيذ", width: 28, kind: .text)) }
            if showReference { columns.append(Column(title: "رقم وتاريخ الاضبارة", width: 32, kind: .text)) }
            return ReportSheet(
                header: header, title: "قائمة الاستقطاعات لـ شهر \(month) - \(group.title)", columns: columns,
                rows: rows.enumerated().map { i, r in
                    let agency = r.entity.isEmpty ? group.title : r.entity
                    var cells = [String(i + 1), r.rank, r.name, ""]
                    if !singleEntity { cells.append(agency) }
                    if showReference { cells.append(directorates.contains(agency) ? r.note : "") }
                    return cells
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
    static func write(_ sheet: ReportSheet, to url: URL, employeeStatement: Bool = false) throws {
        try validate(sheet)
        try package(worksheet: worksheet(sheet, employeeStatement: employeeStatement), styles: workbookStyles(compact: employeeStatement, execution: sheet.executionHeading != nil || sheet.auditLayout), printTitles: sheet.refundBankCount > 0 ? "$1:$2" : "$1:$3", to: url)
    }

    /// ملف بعدة كشوف بالشكل المعتمد: كل كشف في ورقة باسمه، ورأس الكشف يتكرر عند الطباعة.
    static func writeWorkbook(_ sheets: [(name: String, sheet: ReportSheet)], to url: URL) throws {
        for (_, sheet) in sheets { try validate(sheet) }
        var styles = workbookStyles(compact: false, execution: sheets.contains { $0.sheet.executionHeading != nil || $0.sheet.auditLayout })
        if sheets.allSatisfy({ $0.sheet.fitMonthlyTrustRows }) {
            styles = styles.replacingOccurrences(of: "wrapText=\"1\"", with: "shrinkToFit=\"1\"")
        }
        try package(sheets: sheets.map { ($0.name, worksheet($0.sheet)) }, styles: styles, printTitles: "$1:$3", to: url)
    }

    /// لا ننشئ مصنفاً مبتوراً أو أرقاماً لا يمكن لـ Excel تمثيلها بالدقة المعتادة.
    static func validate(_ sheet: ReportSheet) throws {
        let limit = 999_999_999_999_999.0
        guard !sheet.contractRoster || (sheet.columns.count == 7 && sheet.rows.allSatisfy({ $0.count == 7 })) else {
            throw NSError(domain:"XLSXWriter",code:1,userInfo:[NSLocalizedDescriptionKey:tr("أعمدة كشف العقود غير مكتملة.","Incomplete contract roster columns.")])
        }
        let outputColumns = workbookColumns(sheet)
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
              sheet.rows.allSatisfy({ row in row.allSatisfy({ $0.utf16.count <= 32_767 }) && (sheet.fitMonthlyTrustRows || rowHeight(row, columns: outputColumns, compact: sheet.deductionList, executionList: sheet.executionHeading != nil, contractRoster: sheet.contractRoster) <= 409) }) else {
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

    static func rowHeight(_ row: [String], columns: [ReportSheet.Column], compact: Bool = false, executionList: Bool = false, contractRoster: Bool = false) -> Int {
        if contractRoster {
            let font=ReportFont.bold(11.5)
            let height=(1...2).map { c in
                let width=max(1,(columns[c].width-1)*5.25)
                return (row[c] as NSString).boundingRect(with: CGSize(width:width,height:CGFloat.greatestFiniteMagnitude),
                    options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:font],context:nil).height
            }.max() ?? 0
            return max(18,Int(ceil(height))+4)
        }
        let lineCount = columns.enumerated().filter { $0.element.kind == .text }.map { index, column in
            let width = max(1, column.width - (executionList ? 2 : 5))
            return row[index].split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { count, part in
                count + max(1, Int(ceil(Double(part.count) * 1.15 / width)))
            }
        }.max() ?? 1
        if executionList && lineCount <= 1 { return 15 }
        return max(compact ? 20 : 24, lineCount * 16 + (compact ? 4 : 6))
    }

    private static func workbookColumns(_ sheet: ReportSheet) -> [ReportSheet.Column] {
        if sheet.contractRoster {
            let attributes: [NSAttributedString.Key:Any] = [.font:ReportFont.bold(11.5)]
            var measured=[String:Double]()
            func width(_ value:String) -> Double {
                if let cached=measured[value] { return cached }
                let points=(value as NSString).size(withAttributes:attributes).width
                let units=ceil(points/5.25)+2
                measured[value]=units
                return units
            }
            return sheet.columns.enumerated().map { c,column in
                let needed=sheet.rows.reduce(width(column.title)) { max($0,width($1[c])) }
                let limit = c == 2 ? 48.0 : c == 1 ? 22.0 : 255.0
                return .init(title:column.title,width:min(needed,limit),kind:column.kind)
            }
        }
        guard sheet.executionHeading != nil else { return sheet.columns }
        var widths: [Double]
        switch sheet.columns.count {
        case 4: widths = sheet.executionSummary ? [6, 46, 19, 22] : [7, 21, 53, 25]
        case 5: widths = sheet.entityDeduction ? [6, 15, 34, 19, 32] : [6, 15, 38, 19, 28]
        case 6: widths = [6, 15, 34, 19, 28, 32]
        default: return sheet.columns
        }
        widths[0] = max(widths[0], Double(String(sheet.rows.count).count) * 1.3 + 3)
        widths[sheet.amountColumn] = max(widths[sheet.amountColumn], sheet.columns[sheet.amountColumn].width)
        return zip(sheet.columns, widths).map { ReportSheet.Column(title: $0.title, width: $1, kind: $0.kind) }
    }

    static func worksheet(_ sheet: ReportSheet, employeeStatement: Bool = false) -> String {
        let last = letter(sheet.columns.count - 1)
        let execution = sheet.executionHeading
        let compactGrid = execution != nil || sheet.auditLayout
        let summary = sheet.executionSummary
        let columns = workbookColumns(sheet)
        var merges = ["A1:\(last)1"] + sheet.workbookMergedRanges
        let organization = execution == nil ? sheet.header : "قيادة شرطة محافظة الانبار / قسم الحسابات"
        var rows = "<row r=\"1\" ht=\"\(execution == nil ? 24 : 15)\" customHeight=\"1\">" + textCell("A1", organization, style: !compactGrid ? 1 : ExecutionStyle.organization.rawValue) + "</row>"
        if let heading = execution {
            let titleWidth = columns.dropLast().reduce(0) { $0 + $1.width }
            let monthWidth = columns.last!.width
            let height = max(30, ceil(Double(heading.title.count) * 1.4 / (titleWidth - 5)) * 20,
                             ceil(Double(heading.month.count) * 1.15 / (monthWidth - 5)) * 16 + 4)
            rows += "<row r=\"2\" ht=\"\(height)\" customHeight=\"1\">" + textCell("A2", heading.title, style: ExecutionStyle.title.rawValue)
                + textCell("\(last)2", heading.month, style: ExecutionStyle.month.rawValue) + "</row>"
            merges.append("A2:\(letter(columns.count - 2))2")
        } else {
            let titleStyle = sheet.auditLayout ? ExecutionStyle.title.rawValue : 2
            let titleHeight = sheet.auditLayout ? max(30, Int(ceil(Double(sheet.title.count) * 1.4 / max(1, columns.reduce(0) { $0 + $1.width } - 5))) * 20) : 30
            rows += "<row r=\"2\" ht=\"\(titleHeight)\" customHeight=\"1\">" + textCell("A2", sheet.title, style: titleStyle)
                + (1..<columns.count).map { "<c r=\"\(letter($0))2\" s=\"\(titleStyle)\"/>" }.joined() + "</row>"
            merges.append("A2:\(last)2")
        }
        let headingsRow=sheet.comparisonYears.isEmpty ? 3 : 4
        if !sheet.comparisonYears.isEmpty {
            var bands=textCell("A3","الشهر",style:ExecutionStyle.heading.rawValue)
            merges.append("A3:A4")
            for (i,year) in sheet.comparisonYears.enumerated() {
                let start=letter(1+i*2),end=letter(2+i*2)
                bands += textCell("\(start)3",String(year),style:ExecutionStyle.heading.rawValue)
                merges.append("\(start)3:\(end)3")
            }
            rows += "<row r=\"3\" ht=\"22\" customHeight=\"1\">"+bands+"</row>"
        }
        rows += "<row r=\"\(headingsRow)\" ht=\"\(execution == nil ? 22 : 24)\" customHeight=\"1\">" + columns.enumerated().map { c, column in
            if !sheet.comparisonYears.isEmpty && c==0 { return "" }
            let title: String
            if sheet.refundBankCount > 0 { title = sheet.refundHeadings[c] }
            else if sheet.comparisonYears.isEmpty || !sheet.contractStatistics { title = column.title }
            else { title = c.isMultiple(of:2) ? "المسدّد ١٧٪" : "عدد العقود" }
            return textCell("\(letter(c))\(headingsRow)", title, style: !compactGrid ? 3 : ExecutionStyle.heading.rawValue)
        }.joined() + "</row>"
        for (i, values) in sheet.rows.enumerated() {
            let r = i + headingsRow + 1 + (sheet.refundBankCount > 0 && i >= sheet.refundBankCount ? 1 : 0)
            let lastTotal = sheet.highlightLastRow && i == sheet.rows.count - 1
            var cells = ""
            for (c, column) in sheet.columns.enumerated() {
                let ref = "\(letter(c))\(r)"
                if compactGrid {
                    if sheet.refundDivider(i) {
                        cells += textCell(ref, column.title, style: ExecutionStyle.heading.rawValue)
                        continue
                    }
                    let striped = sheet.serialNumber(i).isMultiple(of: 2)
                    if i < sheet.refundBankCount && column.kind == .amount {
                        cells += textCell(ref, values[c], style: (striped ? ExecutionStyle.textStripe : .text).rawValue)
                        continue
                    }
                    if (column.kind == .serial && !(sheet.contractRoster && lastTotal)) || (summary && c == 2) {
                        let count = column.kind == .serial ? sheet.serialNumber(i) : Int(values[c])
                        if let count {
                            cells += "<c r=\"\(ref)\" s=\"\((striped ? ExecutionStyle.integerStripe : .integer).rawValue)\"><v>\(count)</v></c>"
                            continue
                        }
                    }
                    if let value = column.kind == .amount ? sheet.amounts[i] : sheet.workbookNumbers[c]?[i] {
                        let style: ExecutionStyle = value.rounded() == value ? (striped ? .integerStripe : .integer) : (striped ? .decimalStripe : .decimal)
                        let numberStyle: ExecutionStyle = lastTotal ? (value.rounded() == value ? .totalInteger : .totalDecimal) : style
                        cells += "<c r=\"\(ref)\" s=\"\(numberStyle.rawValue)\"><v>\(number(value))</v></c>"
                    } else {
                        cells += textCell(ref, values[c], style: (lastTotal ? ExecutionStyle.totalLabel : (striped ? .textStripe : .text)).rawValue)
                    }
                    continue
                }
                if employeeStatement && i == sheet.rows.count - 1 {
                    if let value = sheet.workbookNumbers[c]?[i] {
                        cells += "<c r=\"\(ref)\" s=\"8\"><v>\(number(value))</v></c>"
                    } else {
                        cells += textCell(ref, values[c], style: 7)
                    }
                    continue
                }
                switch column.kind {
                case .serial:
                    let style = sheet.deductionList ? (i.isMultiple(of: 2) ? 20 : 21) : (i.isMultiple(of: 2) ? 5 : 12)
                    cells += "<c r=\"\(ref)\" s=\"\(style)\"><v>\(i + 1)</v></c>"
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
                    let boldColumn = sheet.deductionList || nameColumn
                    let style = i.isMultiple(of: 2) ? (boldColumn ? 11 : 10) : (boldColumn ? 15 : 14)
                    cells += textCell(ref, values[c], style: style)
                }
            }
            let height = sheet.fitMonthlyTrustRows ? 24 : rowHeight(values, columns: columns, compact: sheet.deductionList, executionList: execution != nil, contractRoster: sheet.contractRoster)
            rows += "<row r=\"\(r)\" ht=\"\(height)\" customHeight=\"1\">\(cells)</row>"
        }
        // سطر المجموع: "المجموع" في الأعمدة قبل المبلغ، والمبلغ بمعادلة SUM.
        let totalRow = sheet.rows.count + 4 + (sheet.refundBankCount > 0 ? 1 : 0)
        let amountCol = sheet.amountColumn
        var totalCells = ""
        for c in 0..<sheet.columns.count {
            let ref = "\(letter(c))\(totalRow)"
            if c == 0 {
                totalCells += textCell(ref, summary ? "المجموع الكلي" : execution != nil ? "مجموع الاستقطاعات" : "المجموع", style: !compactGrid ? 7 : ExecutionStyle.totalLabel.rawValue)
            } else if c == amountCol {
                let col = letter(amountCol)
                let firstDetail = sheet.refundBankCount > 0 ? sheet.refundBankCount + 6 : 4
                let formula = sheet.rows.isEmpty ? "0" : "SUM(\(col)\(firstDetail):\(col)\(totalRow - 1))"
                let style = !compactGrid ? 8 : (sheet.total.rounded() == sheet.total ? ExecutionStyle.totalInteger : .totalDecimal).rawValue
                totalCells += "<c r=\"\(ref)\" s=\"\(style)\"><f>\(formula)</f><v>\(number(sheet.total))</v></c>"
            } else if let heading = execution {
                if summary && c == amountCol - 1 {
                    let formula = sheet.rows.isEmpty ? "0" : "SUM(\(letter(c))4:\(letter(c))\(totalRow - 1))"
                    totalCells += "<c r=\"\(ref)\" s=\"\(ExecutionStyle.totalInteger.rawValue)\"><f>\(formula)</f><v>\(heading.count)</v></c>"
                } else {
                    totalCells += "<c r=\"\(ref)\" s=\"\(ExecutionStyle.totalLabel.rawValue)\"/>"
                }
            } else {
                totalCells += "<c r=\"\(ref)\" s=\"\(c < amountCol ? 7 : 9)\"/>"
            }
        }
        if sheet.showTotal { rows += "<row r=\"\(totalRow)\" ht=\"22\" customHeight=\"1\">\(totalCells)</row>" }

        let labelEnd = amountCol - (summary ? 2 : 1)
        if sheet.showTotal, labelEnd > 0 { merges.append("A\(totalRow):\(letter(labelEnd))\(totalRow)") }
        let cols = columns.enumerated().map { "<col min=\"\($0.offset + 1)\" max=\"\($0.offset + 1)\" width=\"\($0.element.width)\" customWidth=\"1\"/>" }.joined()

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>
        <sheetViews><sheetView rightToLeft="true" \(!compactGrid ? "" : "showGridLines=\"0\"") workbookViewId="0"><pane ySplit="\(headingsRow)" topLeftCell="A\(headingsRow+1)" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A\(headingsRow+1)" sqref="A\(headingsRow+1)"/></sheetView></sheetViews>
        <sheetFormatPr defaultRowHeight="20"/>
        <cols>\(cols)</cols>
        <sheetData>\(rows)</sheetData>
        <mergeCells count="\(merges.count)">\(merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined())</mergeCells>
        <printOptions horizontalCentered="1"/>
        <pageMargins left="\(execution == nil ? 0.4 : 13/25.4)" right="\(execution == nil ? 0.4 : 13/25.4)" top="\(execution == nil ? 0.5 : 12/25.4)" bottom="0.5" header="0.3" footer="0.3"/>
        <pageSetup paperSize="9" orientation="\(sheet.landscape ? "landscape" : "portrait")" fitToWidth="1" fitToHeight="\(sheet.contractStatistics || sheet.refundBankCount > 0 ? 1 : 0)"/>
        </worksheet>
        """
    }

    static let styles = workbookStyles(compact: false)
    private enum ExecutionStyle: Int, CaseIterable {
        case organization = 22, title, month, heading, text, textStripe, integer, integerStripe, decimal, decimalStripe, totalLabel, totalInteger, totalDecimal

        var xml: String {
            let font: Int, fill: Int, border: Int, format: Int, align: String
            switch self {
            case .organization: (font, fill, border, format, align) = (6, 0, 3, 0, "right")
            case .title: (font, fill, border, format, align) = (1, 0, 0, 0, "right")
            case .month: (font, fill, border, format, align) = (6, 0, 0, 0, "left")
            case .heading: (font, fill, border, format, align) = (6, 5, 2, 0, "center")
            case .text, .textStripe: (font, fill, border, format, align) = (6, self == .text ? 0 : 7, 2, 0, "right")
            case .integer, .integerStripe: (font, fill, border, format, align) = (6, self == .integer ? 0 : 7, 2, 3, "center")
            case .decimal, .decimalStripe: (font, fill, border, format, align) = (6, self == .decimal ? 0 : 7, 2, 164, "center")
            case .totalLabel: (font, fill, border, format, align) = (6, 6, 2, 0, "right")
            case .totalInteger, .totalDecimal: (font, fill, border, format, align) = (6, 6, 2, self == .totalInteger ? 3 : 164, "center")
            }
            return "<xf numFmtId=\"\(format)\" fontId=\"\(font)\" fillId=\"\(fill)\" borderId=\"\(border)\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"\(align)\" vertical=\"center\" wrapText=\"\(format == 0 ? 1 : 0)\"/></xf>"
        }
    }

    private static func workbookStyles(compact: Bool, execution: Bool = false) -> String {
        let executionFills = execution ? ["FFE4EEE9", "FFDFEBE4", "FFF6F8F7"].map {
            "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"\($0)\"/><bgColor indexed=\"64\"/></patternFill></fill>"
        }.joined() : ""
        let edges = ["left", "right", "top", "bottom"].map { "<\($0) style=\"thin\"><color rgb=\"FF4A6259\"/></\($0)>" }.joined()
        let executionBorders = execution ? "<border>\(edges)<diagonal/></border><border><bottom style=\"medium\"><color rgb=\"FF264B40\"/></bottom></border>" : ""
        let border = compact ? "FF526764" : "FF9BB7D4"
        return """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
    <numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.###############"/></numFmts>
    <fonts count="7">
    <font><sz val="11"/><name val="Arial"/></font>
    <font><b/><sz val="14"/><name val="Arial"/></font>
    <font><b/><sz val="15"/><color rgb="\(compact ? "FF121212" : "FFFFFFFF")"/><name val="Arial"/></font>
    <font><b/><sz val="11"/><name val="Arial"/></font>
    <font><b/><sz val="11"/><name val="Arial"/></font>
    <font><sz val="10.5"/><name val="Arial"/></font>
    <font><b/><sz val="11.5"/><name val="Arial"/></font>
    </fonts>
    <fills count="\(execution ? 8 : 5)">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="\(compact ? "FFE2ECE7" : "FF1F4E79")"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="\(compact ? "FFE7EEEC" : "FFDDEBF7")"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="\(compact ? "FFFFFFFF" : "FFF3F7FB")"/><bgColor indexed="64"/></patternFill></fill>
    \(executionFills)</fills>
    <borders count="\(execution ? 4 : 2)">
    <border><left/><right/><top/><bottom/><diagonal/></border>
    <border><left style="thin"><color rgb="\(border)"/></left><right style="thin"><color rgb="\(border)"/></right><top style="thin"><color rgb="\(border)"/></top><bottom style="thin"><color rgb="\(border)"/></bottom><diagonal/></border>
    \(executionBorders)</borders>
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    <cellXfs count="\(22 + (execution ? ExecutionStyle.allCases.count : 0))">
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
    <xf numFmtId="0" fontId="6" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <xf numFmtId="0" fontId="6" fillId="4" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    \(execution ? ExecutionStyle.allCases.map(\.xml).joined() : "")</cellXfs>
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
    </styleSheet>
    """
    }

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
    static func columnWidths(_ sheet: ReportSheet, tableWidth: CGFloat, proportions: [CGFloat]? = nil) -> [CGFloat] {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        formatter.maximumFractionDigits = 2
        func measure(_ text: String, _ size: CGFloat) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: ReportFont.bold(size)]).width)
        }
        let totalWidth = sheet.columns.reduce(0) { $0 + $1.width }
        var widths = proportions?.map { $0 * tableWidth / 100 } ?? sheet.columns.map { CGFloat($0.width / totalWidth) * tableWidth }
        var fixed = Set<Int>()
        for (c, column) in sheet.columns.enumerated() {
            let need: CGFloat
            switch column.kind {
            case .serial:
                let font = EntityDeductionPDF.dataFont(column, sheet: sheet)
                need = max(measure(String(max(sheet.rows.count, 1)), font.pointSize), measure(column.title, 11)) + 14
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

/// عند وجود قائمة أسماء وكشف خاص يحدد المستخدم أيهما يشارك.
struct ReportExportSheet: View {
    let group: ReportGroup
    let rows: [ReportRow]
    var fundRows: [FundReport.Row]? = nil
    var foodRows: [FoodContractReport.Row]? = nil
    var healthLists: HealthCareReport.Lists? = nil
    @State private var special = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent(group.title, value: group.month)
                if fundRows != nil || foodRows != nil || healthLists != nil {
                    Picker(tr("الكشف", "Report"), selection: $special) {
                        Text(group.title).tag(true)
                        Text(tr("قائمة الأسماء", "Name list")).tag(false)
                    }
                }
            }
            .navigationTitle(tr("مشاركة الكشف", "Share report"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إغلاق", "Close")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    GroupReportShare(group: group, rows: rows, fundRows: special ? fundRows : nil,
                                     foodRows: special ? foodRows : nil, healthLists: special ? healthLists : nil)
                }
            }
        }
        .environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
        .presentationDetents([.medium])
    }
}

struct GroupReportShare: View {
    let group: ReportGroup
    let rows: [ReportRow]
    var fundRows: [FundReport.Row]? = nil
    var foodRows: [FoodContractReport.Row]? = nil
    var healthLists: HealthCareReport.Lists? = nil
    var preview: URL? = nil

    var body: some View {
        ReportFileShareMenu(pdf: {
            if let preview { return preview }
            return try await file(.pdf)
        }, excel: { try await file(.excel) })
    }

    private func file(_ format: ExportFormat) async throws -> URL {
        try await ReportFiles.file(group: group, rows: rows, fundRows: fundRows,
                                   foodRows: foodRows, healthLists: healthLists, format: format)
    }
}

enum ReportFiles {
    static func preview(group: ReportGroup, rows: [ReportRow], fundRows: [FundReport.Row]? = nil,
                        foodRows: [FoodContractReport.Row]? = nil, healthLists: HealthCareReport.Lists? = nil) async throws -> URL {
        try await file(group: group, rows: rows, fundRows: fundRows, foodRows: foodRows, healthLists: healthLists, format: .pdf)
    }

    static func file(group: ReportGroup, rows: [ReportRow], fundRows: [FundReport.Row]? = nil,
                     foodRows: [FoodContractReport.Row]? = nil, healthLists: HealthCareReport.Lists? = nil,
                     format: ExportFormat) async throws -> URL {
        try await PDFWork.run {
            let name: String
            if fundRows != nil { name = FundReport.fileName(month: group.month) }
            else if foodRows != nil { name = FoodContractReport.fileName(month: group.month) }
            else if healthLists != nil { name = HealthCareReport.fileName(month: group.month) }
            else { name = ReportSheet.fileName(for: group) }
            return try output(name: name, format: format) { url in
                if format == .pdf {
                    if let fundRows { try FundReport.writePDF(fundRows, month: group.month, to: url) }
                    else if let foodRows { try FoodContractReport.writePDF(foodRows, month: group.month, to: url) }
                    else if let healthLists { try HealthCareReport.writePDF(healthLists, month: group.month, to: url) }
                    else { try PDFReportWriter.write(ReportSheet.make(group: group, rows: rows), to: url) }
                    try PDFDecor.apply(to: url)
                } else if let fundRows { try FundReport.writeExcel(fundRows, month: group.month, to: url) }
                else if let foodRows { try FoodContractReport.writeExcel(foodRows, month: group.month, to: url) }
                else if let healthLists { try HealthCareReport.writeExcel(healthLists, month: group.month, to: url) }
                else { try XLSXWriter.write(ReportSheet.make(group: group, rows: rows), to: url) }
            }
        }
    }

    nonisolated static func output(name: String, format: ExportFormat, write: (URL) throws -> Void) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-")).appendingPathExtension(format == .pdf ? "pdf" : "xlsx")
        do { try write(url); return url }
        catch { try? FileManager.default.removeItem(at: folder); throw error }
    }

    static func table(name: String, format: ExportFormat, employeeStatement: Bool = false, sheet: @escaping () throws -> ReportSheet) async throws -> URL {
        try await PDFWork.run {
            let report = try sheet()
            return try output(name: name, format: format) { url in
                if format == .excel { try XLSXWriter.write(report, to: url, employeeStatement: employeeStatement) }
                else { try PDFReportWriter.write(report, to: url); try PDFDecor.apply(to: url) }
            }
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
