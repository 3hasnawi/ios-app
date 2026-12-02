import Foundation
import ZIPFoundation

nonisolated struct ImportedEmployee: Sendable {
    var name: String
    var rank: String
    var workplace: String
    var netSalary: Double?
    /// مبالغ من أعمدة ورقة الرواتب لتقاريرها (صندوق الشهداء، الرعاية الصحية...)
    /// ومن أزواج "اسم الاستقطاع / مبلغ الاستقطاع" (مثل شركة عراق الجوال). القيم غير الصفرية فقط.
    var items: [String: Double] = [:]
    /// حقول تقرير الراتب (المخصصات، الاستقطاعات، بيانات الموظف) كما في الملف، غير الفارغة فقط.
    var details: [String: String] = [:]
    /// صف الورقة بكامل أعمدته، منفصل عن الحقول المستخدمة في الحسابات الحالية.
    var rawColumnsData: Data? = nil
}

nonisolated struct ImportedDeduction: Sendable {
    var employeeName: String
    var title: String
    var amount: Double?
    var note: String
    var rank: String = ""
}

/// تحفظ الحالة ضمن الملاحظة حتى تدخل النسخ الاحتياطية القديمة دون تغيير مخطط القاعدة.
nonisolated enum DeductionStatus {
    static let prefix = "⟦حالة الاستقطاع:"
    private static let values = Dictionary(["موقوف", "هارب", "محكوم"].map { (ArabicText.normalize($0), $0) }, uniquingKeysWith: { first, _ in first })
    static func recognized(_ value: String) -> String? {
        values[ArabicText.normalize(value)]
    }
    static func encode(_ status: String, note: String) -> String {
        "\(prefix)\(status)⟧" + (note.isEmpty ? "" : "\n" + note)
    }
    static func read(_ note: String, amount: Double?) -> String? {
        guard amount == nil, note.hasPrefix(prefix), let end = note.range(of: "⟧") else { return nil }
        return recognized(String(note[note.index(note.startIndex, offsetBy: prefix.count)..<end.lowerBound]))
    }
}

nonisolated enum AnnualDeductionAmount {
    /// لا نحول نصاً يحتوي أرقاماً إلى مبلغ بالتخمين.
    static func parse(_ input: String) -> Double? {
        let text = ArabicText.latinDigits(input).replacingOccurrences(of: "٬", with: "")
            .replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "٫", with: ".")
            .filter { !$0.isWhitespace }
        guard !text.isEmpty, text.allSatisfy({ "0123456789.+-eE".contains($0) }),
              let amount = Double(text), amount.isFinite, amount >= 0 else { return nil }
        return amount
    }
}

nonisolated struct ImportedExecutionAccount: Sendable {
    var entity: String
    var iban: String
    var branch: String
    var swift: String
    var localAccount: String? = nil
}

/// خلل في خلية IBAN؛ تبقى القيمة الأصلية ظاهرة في مراجعة الاستيراد لتصحيحها في Excel.
nonisolated struct InvalidExecutionAccount: Sendable, Identifiable {
    enum Reason: Sendable {
        case empty, missingPrefix, wrongLength(Int), invalidCharacters, invalidChecksum

        var explanation: String {
            switch self {
            case .empty: tr("الخلية فارغة.", "The cell is empty.")
            case .missingPrefix: tr("الرقم لا يبدأ بـ IQ، لذلك ليس IBAN عراقياً كاملاً.", "The number doesn't start with IQ, so it isn't a complete Iraqi IBAN.")
            case .wrongLength(let count): tr("الطول \(Num.format(count)) خانة، والمطلوب 23 خانة.", "It has \(count) characters; 23 are required.")
            case .invalidCharacters: tr("يحتوي على رموز غير مقبولة في IBAN.", "It contains characters not allowed in an IBAN.")
            case .invalidChecksum: tr("خانات التحقق في IBAN غير صحيحة.", "The IBAN check digits are invalid.")
            }
        }

        var solution: String {
            switch self {
            case .empty: tr("أدخل IBAN الكامل من مستند البنك بعد ضبط الخلية كنص.", "Enter the full IBAN from the bank document after formatting the cell as Text.")
            case .missingPrefix: tr("استبدل رقم الحساب بـIBAN الكامل من البنك، واضبط خلية Excel كنص؛ لا تضف IQ بالتخمين.",
                                     "Replace the account number with the complete bank-issued IBAN and format the Excel cell as Text; don't guess the IQ prefix.")
            case .wrongLength: tr("راجع الرقم الأصلي لدى البنك وأدخل الخانات الناقصة في خلية نصية؛ لا تضف أصفاراً بالتخمين.",
                                  "Check the bank-issued number and enter the missing characters in a Text cell; don't guess zeros.")
            case .invalidCharacters: tr("الصق IBAN الأصلي كنص دون علامات أو رموز إضافية.", "Paste the original IBAN as Text without extra symbols.")
            case .invalidChecksum: tr("طابق IBAN مع مستند البنك وصحّح الرقم الأصلي.", "Compare the IBAN with the bank document and correct the source number.")
            }
        }
    }

    let location: String
    let entered: String
    let reason: Reason
    var id: String { location }
    var displayValue: String { entered.isEmpty ? tr("خلية فارغة", "Empty cell") : entered }
}

nonisolated struct ImportResult: Sendable {
    /// الأمانات دفتر مستقل؛ يمنع تمرير صفوفه إلى مستورد الرواتب الشهري.
    var hasSalaryTrust = false
    var employees: [ImportedEmployee] = []
    var deductions: [ImportedDeduction] = []
    var annualDeductions: [Int: [ImportedDeduction]] = [:]
    var annualErrors: [String] = []
    var amountErrors: [String] = []
    var accounts: [ImportedExecutionAccount] = []
    var invalidAccountDetails: [InvalidExecutionAccount] = []
    var invalidAccounts: Int { invalidAccountDetails.count }
    /// أسباب عدم فهم بعض الأوراق (للتنبيه).
    var problems: [String] = []

    mutating func merge(_ other: ImportResult) {
        hasSalaryTrust = hasSalaryTrust || other.hasSalaryTrust
        employees += other.employees
        deductions += other.deductions
        for (month, records) in other.annualDeductions {
            if annualDeductions[month] != nil {
                annualErrors.append(tr("يتكرر الشهر نفسه في أكثر من ورقة؛ افصل البيانات أو راجعها قبل الاستيراد.", "The same month appears in multiple sheets; separate or review the data before importing."))
            } else { annualDeductions[month] = records }
        }
        annualErrors += other.annualErrors
        amountErrors += other.amountErrors
        accounts += other.accounts
        invalidAccountDetails += other.invalidAccountDetails
        problems += other.problems
    }
}

nonisolated enum ImportError: LocalizedError {
    case cannotOpen(String)
    case noData(String)
    /// الملف فُتح لكن لم تُفهم أوراقه: لكل ورقة سبب.
    case unrecognized(String, [String])

    var errorDescription: String? {
        switch self {
        case .cannotOpen(let file):
            return tr("تعذّر فتح الملف \(file): ليس ملف xlsx سليماً (ربما بصيغة xls قديمة أو تالف أو محمي بكلمة سر). افتحه في Excel واحفظه بصيغة xlsx.",
                      "Couldn't open \(file): not a valid xlsx file (maybe old .xls, damaged or password-protected). Open it in Excel and save as xlsx.")
        case .noData(let file):
            return tr("لم يُعثر في \(file) على عمود \"الاسم\" مع عمود صافي الراتب أو مبلغ الاستقطاع.", "\(file) has no \"name\" column with a net salary or deduction amount column.")
        case .unrecognized(let file, let reasons):
            let intro = tr("الملف \(file) غير متوافق مع نظام التطبيق:", "\(file) doesn't match the app's format:")
            let help = tr("المطلوب: رواتب (الاسم/Name_m وصافي الراتب)، أو استقطاعات (الاسم والمبلغ)، أو أمانات (الاسم والصافي والشهر والسنة والحالة)، أو حسابات جهات (جهة التنفيذ ورقم الايبان). العناوين في أول ٢٠ صفاً.",
                          "Expected: payroll (name and net salary), deductions (name and amount), salary trust (name, amount, month, year and status), or entity accounts (entity and IBAN). Headers must be within the first 20 rows.")
            return ([intro] + reasons.map { "• " + $0 } + [help]).joined(separator: "\n")
        }
    }
}

/// يقرأ ملفات Excel (xlsx) أو CSV ويتعرف على الأوراق والأعمدة من العناوين.
///
/// - ورقة فيها الاسم + صافي الراتب ← ورقة موظفين (أعمدة الاستقطاع داخلها لا تُقرأ).
/// - ملف الأمانات بعناوين أشهر القيود وحالة الصرف ← إشارة مستقلة، لا صفوف رواتب شهرية.
/// - ورقة فيها الاسم + المبلغ (بدون صافي راتب) ← ورقة الاستقطاعات، وهي المصدر الوحيد للاستقطاعات.
///
/// ملف xlsx يُقرأ صفاً صفاً (XMLParser) لأن ورقة رواتب كبيرة قد تتجاوز 50 ميغابايت من XML.
nonisolated enum ExcelImporter {

    static func load(url: URL, progress: ProgressSink? = nil) throws -> ImportResult {
        var result = ImportResult()
        switch url.pathExtension.lowercased() {
        case "csv", "txt":
            let sheet = SheetParser()
            try readCSV(url, consume: sheet.consume)
            sheet.finish()
            result.merge(sheet.result)
            progress?(1)
        default:
            try readXLSX(url, into: &result, progress: progress)
        }
        if !result.amountErrors.isEmpty { throw ImportError.unrecognized(url.lastPathComponent, Array(result.amountErrors.prefix(20))) }
        if !result.annualErrors.isEmpty {
            throw ImportError.unrecognized(url.lastPathComponent, Array(result.annualErrors.prefix(20)))
        }
        if result.hasSalaryTrust {
            guard result.employees.isEmpty, result.deductions.isEmpty, result.annualDeductions.isEmpty,
                  result.accounts.isEmpty, result.invalidAccountDetails.isEmpty else {
                throw ImportError.unrecognized(url.lastPathComponent, [tr("ملف الأمانات يجب أن يكون مستقلاً عن الرواتب والاستقطاعات والحسابات. لم تُحفظ أي بيانات.", "Trust entries must be in a separate file from payroll, deductions and accounts. No data was saved.")])
            }
            return result
        }
        if !result.annualDeductions.isEmpty && (!result.employees.isEmpty || !result.deductions.isEmpty || !result.accounts.isEmpty || !result.invalidAccountDetails.isEmpty || !result.problems.isEmpty) {
            throw ImportError.unrecognized(url.lastPathComponent, [tr("الملف يجمع استقطاعات سنوية وبيانات أخرى؛ افصلها في ملفات مستقلة قبل الاستيراد.", "This file combines annual deductions with other data; separate the files before importing.")])
        }
        if result.employees.isEmpty && result.deductions.isEmpty && result.annualDeductions.isEmpty && result.accounts.isEmpty && result.invalidAccountDetails.isEmpty {
            throw ImportError.unrecognized(url.lastPathComponent, result.problems.isEmpty
                ? [tr("لا توجد صفوف بيانات في الملف.", "The file has no data rows.")] : result.problems)
        }
        return result
    }

    // MARK: - xlsx

    private static func readXLSX(_ url: URL, into result: inout ImportResult, progress: ProgressSink?) throws {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw ImportError.cannotOpen(url.lastPathComponent)
        }

        // كل جزء XML يُفك إلى ملف مؤقت ثم يُقرأ منه بالتدريج، بدل تحميله كاملاً في الذاكرة
        // (ملف xlsx بحجم 9 ميغابايت قد يصير مئات الميغابايتات من XML).
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let index = try CheckedArchive.Index(archive)
        let sheets = index.entries.filter {
            $0.path.hasPrefix("xl/worksheets/") && $0.path.hasSuffix(".xml") && !$0.path.contains("_rels")
        }
        guard !sheets.isEmpty else { throw ImportError.cannotOpen(url.lastPathComponent) }

        // التقدّم بحسب حجم أجزاء XML: النصوص المشتركة ثم كل ورقة (فكّ الضغط ثم القراءة).
        let stringsEntry = index["xl/sharedStrings.xml"]
        let expanded = try CheckedArchive.total(sheets + [stringsEntry].compactMap { $0 }, limit: 2 * 1024 * 1024 * 1024)
        let total = Double(max(1, expanded))
        var done = 0.0

        var sharedStrings: [String] = []
        if let entry = stringsEntry {
            let file = try extract(entry, from: archive, to: tempDir)
            sharedStrings = try SharedStringsReader.read(file)
            try? FileManager.default.removeItem(at: file)
            done += Double(entry.uncompressedSize)
            progress?(done / total)
        }

        let sheetNames = try WorkbookSheetNames.read(archive: archive, index: index, directory: tempDir)
        let fileYears = WorkbookSheetNames.years(in: url.deletingPathExtension().lastPathComponent)
        for (sheetIndex, entry) in sheets.enumerated() {
            let sheet = SheetParser()
            sheet.sheetName = sheetNames[entry.path] ?? (sheets.count > 1 ? tr("الورقة \(sheetIndex + 1)", "Sheet \(sheetIndex + 1)") : tr("الورقة", "Sheet"))
            let years = fileYears.union(WorkbookSheetNames.years(in: sheetNames[entry.path] ?? ""))
            sheet.annualYear = years.count == 1 ? years.first : nil
            let size = Double(entry.uncompressedSize)
            let file = try extract(entry, from: archive, to: tempDir)
            progress?((done + size * 0.15) / total)
            let base = done
            try autoreleasepool {
                try WorksheetReader.read(file, sharedStrings: sharedStrings, onProgress: { read in
                    progress?((base + size * (0.15 + 0.85 * read)) / total)
                }) {
                    sheet.consume($0)
                }
            }
            try? FileManager.default.removeItem(at: file)
            sheet.finish()
            result.merge(sheet.result)
            done += size
            progress?(done / total)
        }
    }

    private static func extract(_ entry: Entry, from archive: Archive, to dir: URL) throws -> URL {
        let file = dir.appendingPathComponent(UUID().uuidString + ".xml")
        try CheckedArchive.write(entry, from: archive, to: file, limit: 1024 * 1024 * 1024)
        return file
    }

    // MARK: - csv

    private static func readCSV(_ url: URL, consume: ([String]) -> Void) throws {
        let data = try BoundedFile.read(url, limit: 128 * 1024 * 1024)
        let windowsArabic = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))
        guard var content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: windowsArabic) else {
            throw ImportError.cannotOpen(url.lastPathComponent)
        }
        if content.hasPrefix("\u{FEFF}") { content.removeFirst() }

        let firstLine = content.prefix { !$0.isNewline }
        let separator: Character = firstLine.filter { $0 == ";" }.count > firstLine.filter { $0 == "," }.count ? ";" : ","

        var row: [String] = []
        var field = ""
        var inQuotes = false
        var i = content.startIndex
        while i < content.endIndex {
            let char = content[i]
            content.formIndex(after: &i)
            if inQuotes {
                if char == "\"" {
                    if i < content.endIndex, content[i] == "\"" {   // "" داخل الاقتباس تعني علامة " واحدة
                        field.append("\"")
                        content.formIndex(after: &i)
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(char)
                }
            } else if char == "\"" {
                inQuotes = true
            } else if char == separator {
                guard row.count < 16_383 else { throw ImportError.cannotOpen(url.lastPathComponent) }
                row.append(field); field = ""
            } else if char.isNewline {
                row.append(field); field = ""
                try Task.checkCancellation()
                consume(row); row = []
            } else {
                field.append(char)
            }
        }
        guard !inQuotes else { throw ImportError.cannotOpen(url.lastPathComponent) }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            consume(row)
        }
    }
}

// MARK: - التعرف على الأعمدة

/// يستقبل صفوف ورقة واحدة بالترتيب: يبحث عن صف العناوين ثم يقرأ البيانات.
nonisolated final class SheetParser {

    enum Synonyms {
        static let name = ["الاسم", "اسم الموظف", "الاسم الكامل", "الاسم الثلاثي", "الاسم الرباعي", "Name_m", "name"]
        static let rank = ["الرتبة", "الرتبه", "rank"]
        static let netSalary = ["صافي الراتب", "الراتب الصافي", "الصافي", "صافي", "net salary", "net"]
        static let workplace = ["محل العمل", "مكان العمل", "جهة العمل", "NO_markaz", "المركز", "القسم", "الوحدة", "الدائرة", "اسم المديرية", "workplace"]
        static let amount = ["مبلغ الاستقطاع", "مبلغ القسط", "المبلغ", "مبلغ", "القسط", "amount"]
        static let title = ["جهة التنفيذ", "نوع الاستقطاع", "جهة الاستقطاع", "اسم الفرع", "الفرع", "الجهة المستفيدة", "الجهة", "اسم المصرف", "المصرف",
                            "اسم الاستقطاع", "الاستقطاع", "البيان", "السبب", "type"]
        static let note = ["رقم وتاريخ الاضبارة", "رقم الاضبارة", "الاضبارة", "الملاحظات", "ملاحظات", "ملاحظة", "note"]
        /// صفوف المجاميع في آخر الكشوف ليست أسماء موظفين.
        static let totals = ["المجموع", "مجموع", "الاجمالي", "اجمالي", "المجموع الكلي", "المجموع العام", "الاجمالي العام"]
        /// أعمدة ورقة الرواتب التي تُحفظ لتقاريرها: كل عنوان يحتوي إحدى هذه الكلمات.
        static let itemKeywords = ["صندوق", "شهداء", "رعاية", "نشاط", "نادي", "تامين", "ضريبة", "توقيفات", "تقاعد", "حماية",
                                   "تضمين", "ايراد", "رسم", "جوال", "اتصالات", "استقطاعات المصارف", "مجموع الاستقطاعات"]
        /// أزواج (اسم الجهة، المبلغ) داخل ورقة الرواتب.
        /// أعمدة تقرير الراتب (بنفس أسماء ورقة الرواتب المعتمدة).
        static let reportFields = [
            "الدرجة الوظيفية", "اسم الوكالة", "اسم المديرية", "NO_markaz",
            "الاسمي", "عدد العلاوات", "الخطورة", "الارزاق", "الاستثنائية", "الاطفال", "الزوجية", "الشهادة", "منصب",
            "مخصصات صنف", "نسبة الصنف", "جامعية", "مخصصات نقل", "مؤقتة", "اضافية", "مخصصات اخرى", "لقب علمي", "نسبة من الاسمي",
            "الاستحقاق", "توقيفات تقاعدية", "الرعاية الصحية", "صندوق الشهداء", "نشاط صحي", "نشاط رياضي", "الضريبة", "تضمين",
            "ايراد نهائي", "تامين صحي", "مجموع استقطاعات المصارف", "حماية الاجتماعية", "رسم طابع", "اسم الاستقطاع", "مبلغ الاستقطاع",
            "2اسم الاستقطاع", "2مبلغ الاستقطاع", "% استقطاع 3", "مجموع الاستقطاعات", "استقطاع مؤقت", "اسم استقطاع المؤقته",
            "عدد الاطفال", "الحالة الزوجية", "الحالة الاجتماعية", "التحصيل الدراسي",
            "اسم الشهدة", "اسم الشهادة", "اسم المنصب", "اسم الصنف", "اسم المخصصات الاخرى", "اسم اللقب العلمي",
            "الرقم الوظيفي", "الرقم الموحد", "رقم الضمان الصحي", "طريقة الدفع", "توطين المصرف", "IBAN", "الرفرنس", "ملاحظات عامه", "ملاحظات",
        ]
        // في تدقيق التغيّرات نميّز العمود الفارغ عن غياب العمود، ونحتفظ بالصفر الصريح.
        static let reviewFields: Set<String> = ["عدد الاطفال", "الحالة الزوجية", "الحالة الاجتماعية", "الزوجية",
                                              "اسم الشهدة", "اسم الشهادة", "التحصيل الدراسي", "الشهادة"]
        // يقبل الاستقطاع الثاني الرقم قبل العنوان أو بعده، بالأرقام العربية أو اللاتينية.
        static let pairs: [([String], [String])] = [
            (["اسم الاستقطاع"], ["مبلغ الاستقطاع"]),
            (["2اسم الاستقطاع", "اسم الاستقطاع 2"], ["2مبلغ الاستقطاع", "مبلغ الاستقطاع 2"]),
            (["اسم استقطاع المؤقته", "اسم استقطاع المؤقتة"], ["استقطاع مؤقت"])
        ]
    }

    private struct EmployeeColumns {
        var name: Int
        var rank: Int?
        var workplace: Int?
        var netSalary: Int
        var headers: [String] = []
        /// (العمود، عنوانه كما في الملف)
        var items: [(Int, String)] = []
        var pairs: [(name: Int, amount: Int, fallback: String)] = []
        /// (العمود، اسم الحقل) لتقرير الراتب.
        var details: [(Int, String)] = []
    }

    private struct DeductionColumns {
        var name: Int
        var amount: Int
        var title: Int?
        var note: Int?
        var rank: Int?
        var month: Int?
        var skipEmptyAmount: Bool
    }

    private struct AccountColumns {
        var entity: Int
        var iban: Int
        var branch: Int?
        var swift: Int?
    }

    private enum Mode {
        case findingHeader(rowsSeen: Int)
        case employees(EmployeeColumns)
        case deductions(DeductionColumns)
        case accounts(AccountColumns)
        case skip
    }

    private(set) var result = ImportResult()
    private var mode = Mode.findingHeader(rowsSeen: 0)
    /// اسم الورقة في رسائل الخطأ.
    var sheetName = ""
    var annualYear: Int?
    private var annualMonthKeys: [String: Int] = [:]
    /// أول عناوين رآها مع عمود الاسم، لشرح سبب الرفض.
    private var nameRowHeaders: [String]?
    private var accountHeaderFound = false
    private var rowsRead = 0
    /// لكل عمود مبلغ: كم مرة ظهر كل اسم جهة، لإلحاق المبالغ التي اسمها فارغ بالجهة الغالبة.
    private var pairNames: [String: [String: Int]] = [:]
    private let nameHeaders = Set((Synonyms.name + Synonyms.totals).map(ArabicText.normalize))

    func consume(_ row: [String]) {
        rowsRead += 1
        switch mode {
        case .findingHeader(let seen):
            if let detected = detectHeader(row) {
                mode = detected
            } else {
                mode = seen >= 20 ? .skip : .findingHeader(rowsSeen: seen + 1)
            }
        case .employees(let columns):
            readEmployee(row, columns)
        case .deductions(let columns):
            readDeduction(row, columns)
        case .accounts(let columns):
            readAccount(row, columns)
        case .skip:
            break
        }
    }

    private func detectHeader(_ row: [String]) -> Mode? {
        if Self.isSalaryTrustHeader(row) {
            result.hasSalaryTrust = true
            return .skip
        }
        let headers = row.map(ArabicText.normalize)
        var used = Set<Int>()
        // ملفات حسابات الجهات مستقلة عن الرواتب، وقد تضم عمود «المبلغ» الفارغ.
        if let entity = Self.column(["جهة التنفيذ", "الجهة", "المديرية"], in: headers, used: &used, exactOnly: true),
           let iban = Self.column(["رقم الايبان", "الايبان", "iban"], in: headers, used: &used) {
            accountHeaderFound = true
            let branch = Self.column(["الفرع", "اسم الفرع"], in: headers, used: &used)
            let swift = Self.column(["swift", "رمز السويفت"], in: headers, used: &used)
            return .accounts(AccountColumns(entity: entity, iban: iban, branch: branch, swift: swift))
        }
        used.removeAll()
        guard let name = Self.column(Synonyms.name, in: headers, used: &used, exactOnly: true) else { return nil }
        nameRowHeaders = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        if let net = Self.column(Synonyms.netSalary, in: headers, used: &used) {
            let rank = Self.column(Synonyms.rank, in: headers, used: &used)
            let workplace = Self.column(Synonyms.workplace, in: headers, used: &used)
            var columns = EmployeeColumns(name: name, rank: rank, workplace: workplace, netSalary: net)
            columns.headers = row
            func pairKey(_ value: String) -> String {
                ArabicText.normalize(ArabicText.latinDigits(value)).filter { !$0.isWhitespace }
            }
            let pairHeaders = row.map(pairKey)
            for (nameHeaders, amountHeaders) in Synonyms.pairs {
                let names = Set(nameHeaders.map(pairKey)), amounts = Set(amountHeaders.map(pairKey))
                guard let nc = pairHeaders.indices.first(where: { !used.contains($0) && names.contains(pairHeaders[$0]) }),
                      let ac = pairHeaders.indices.first(where: { !used.contains($0) && amounts.contains(pairHeaders[$0]) }) else { continue }
                // مبلغ بلا اسم جهة يُحفظ باسم عمود المبلغ حتى لا يضيع من المجموع.
                columns.pairs.append((nc, ac, row[ac].trimmingCharacters(in: .whitespacesAndNewlines)))
                used.insert(nc)
                used.insert(ac)
            }
            let keywords = Synonyms.itemKeywords.map(ArabicText.normalize)
            for (col, header) in headers.enumerated() where !used.contains(col) && !header.isEmpty && !header.contains("%") {
                guard keywords.contains(where: { header.contains($0) }), !header.hasPrefix(ArabicText.normalize("اسم")) else { continue }
                let title = row[col].trimmingCharacters(in: .whitespacesAndNewlines)
                columns.items.append((col, title.isEmpty ? header : title))
            }
            let fields = Dictionary(Synonyms.reportFields.map { (ArabicText.normalize($0), $0) }, uniquingKeysWith: { a, _ in a })
            let secondName = Set(Synonyms.pairs[1].0.map(pairKey))
            let secondAmount = Set(Synonyms.pairs[1].1.map(pairKey))
            for (col, header) in headers.enumerated() {
                // توحيد الحقلين أيضاً لتقرير الراتب الذي يستخدم الاسمين الأصليين.
                let key = secondName.contains(pairHeaders[col]) ? "2اسم الاستقطاع" :
                    (secondAmount.contains(pairHeaders[col]) ? "2مبلغ الاستقطاع" : fields[header])
                if let key, !columns.details.contains(where: { $0.1 == key }) { columns.details.append((col, key)) }
            }
            return .employees(columns)
        }
        if let amount = Self.column(Synonyms.amount, in: headers, used: &used) {
            // كشف التنفيذ والمصارف يحتوي اسم المصرف واسم الفرع معاً؛ الفرع هو الجهة الكاملة.
            let branchFormat = headers.contains(ArabicText.normalize("اسم المصرف")) &&
                headers.contains(ArabicText.normalize("الرتبة")) &&
                headers.contains(ArabicText.normalize("الملاحظات"))
            let branch = branchFormat ? Self.column(["اسم الفرع", "الفرع"], in: headers, used: &used, exactOnly: true) : nil
            let title = branch ?? Self.column(Synonyms.title, in: headers, used: &used)
            let note = Self.column(Synonyms.note, in: headers, used: &used)
            let rank = Self.column(Synonyms.rank, in: headers, used: &used)
            let month = Self.column(["شهر", "الشهر", "month"], in: headers, used: &used, exactOnly: true)
            return .deductions(DeductionColumns(name: name, amount: amount, title: title, note: note, rank: rank, month: month,
                                                 skipEmptyAmount: branch != nil && month == nil))
        }
        return .skip
    }

    private func amount(_ row: [String], _ index: Int?) -> Double? {
        let input = cell(row, index)
        let value = ArabicText.number(from: input)
        if !["", "-", "—", "–"].contains(input) && value == nil && result.amountErrors.count < 20 {
            result.amountErrors.append(tr("\(sheetName)، السطر \(rowsRead)، العمود \((index ?? 0) + 1): مبلغ غير صالح.", "\(sheetName), row \(rowsRead), column \((index ?? 0) + 1): invalid amount."))
        }
        return value
    }
    private func readEmployee(_ row: [String], _ columns: EmployeeColumns) {
        let name = cell(row, columns.name)
        guard !name.isEmpty, !nameHeaders.contains(ArabicText.normalize(name)) else { return }

        var items: [String: Double] = [:]
        for (col, title) in columns.items {
            if let v = amount(row, col), v != 0 { items[title, default: 0] += v }
        }
        for pair in columns.pairs {
            guard let v = amount(row, pair.amount), v != 0 else { continue }
            let title = cell(row, pair.name)
            if !title.isEmpty { pairNames[pair.fallback, default: [:]][title, default: 0] += 1 }
            // اسم فارغ: يُحفظ مؤقتاً باسم عمود المبلغ، ويُلحق بالجهة الغالبة بعد آخر صف.
            items[title.isEmpty ? pair.fallback : title, default: 0] += v
        }
        var details: [String: String] = [:]
        for (col, key) in columns.details {
            let value = cell(row, col).trimmingCharacters(in: .whitespacesAndNewlines)
            if (!value.isEmpty && value != "0") || Synonyms.reviewFields.contains(key) { details[key] = value }
        }
        result.employees.append(ImportedEmployee(
            name: name,
            rank: cell(row, columns.rank),
            workplace: cell(row, columns.workplace),
            netSalary: amount(row, columns.netSalary),
            items: items,
            details: details,
            rawColumnsData: PayrollColumnSnapshot.encode(headers: columns.headers, values: row)
        ))
    }

    private func readDeduction(_ row: [String], _ columns: DeductionColumns) {
        let name = cell(row, columns.name)
        if name.isEmpty {
            if columns.month != nil && !row.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }), result.annualErrors.count < 20 {
                result.annualErrors.append(tr("\(sheetName)، السطر \(rowsRead): اسم الموظف فارغ.", "\(sheetName), row \(rowsRead): employee name is empty."))
            }
            return
        }
        guard !nameHeaders.contains(ArabicText.normalize(name)) else { return }

        let amountText = cell(row, columns.amount)
        let amount = columns.month == nil ? ArabicText.number(from: amountText) : AnnualDeductionAmount.parse(amountText)
        // لا تُسجّل الأسطر الخالية أو الصفرية في كشف التنفيذ الشهري؛ تبقى القيم غير المفهومة للمراجعة.
        if columns.skipEmptyAmount && (["", "-", "—", "–"].contains(amountText) || amount == 0) { return }
        if columns.month == nil && !["", "-", "—", "–"].contains(amountText) && amount == nil && DeductionStatus.recognized(amountText) == nil && result.amountErrors.count < 20 {
            result.amountErrors.append(tr("\(sheetName)، السطر \(rowsRead): مبلغ استقطاع غير صالح.", "\(sheetName), row \(rowsRead): invalid deduction amount."))
        }
        let title = cell(row, columns.title)
        if let monthColumn = columns.month {
            guard let year = annualYear else {
                if result.annualErrors.isEmpty { result.annualErrors.append(tr("\(sheetName): تعذّر تحديد سنة واحدة من اسم الملف والورقة.", "\(sheetName): could not determine a single year from the file and sheet names.")) }
                return
            }
            let monthText = cell(row, monthColumn)
            let monthKey: Int
            if let cached = annualMonthKeys[monthText] { monthKey = cached }
            else {
                let years = WorkbookSheetNames.years(in: monthText)
                let parsed = MonthName.sortKey("\(monthText) \(year)")
                monthKey = (years.isEmpty || years == Set([year])) ? parsed : 0
                annualMonthKeys[monthText] = monthKey
            }
            guard monthKey / 100 == year, (1...12).contains(monthKey % 100), !title.isEmpty else {
                if result.annualErrors.count < 20 { result.annualErrors.append(tr("\(sheetName)، السطر \(rowsRead): شهر أو جهة غير صالحين.", "\(sheetName), row \(rowsRead): invalid month or entity.")) }
                return
            }
            let status = amount == nil ? DeductionStatus.recognized(amountText) : nil
            guard (amount?.isFinite == true && (amount ?? -1) >= 0) || status != nil else {
                if result.annualErrors.count < 20 { result.annualErrors.append(tr("\(sheetName)، السطر \(rowsRead): مبلغ غير صالح أو حالة غير معروفة.", "\(sheetName), row \(rowsRead): invalid amount or unknown status.")) }
                return
            }
            let note = cell(row, columns.note)
            result.annualDeductions[monthKey, default: []].append(ImportedDeduction(employeeName: name, title: title, amount: amount,
                note: status.map { DeductionStatus.encode($0, note: note) } ?? note, rank: cell(row, columns.rank)))
            return
        }
        guard amount != nil || !title.isEmpty else { return }
        result.deductions.append(ImportedDeduction(
            employeeName: name,
            title: title.isEmpty ? "استقطاع" : title,
            amount: amount,
            note: cell(row, columns.note),
            rank: cell(row, columns.rank)
        ))
    }

    private func readAccount(_ row: [String], _ columns: AccountColumns) {
        let entity = cell(row, columns.entity)
        guard !entity.isEmpty else { return }
        let entered = cell(row, columns.iban)
        let iban = Self.cleanIBAN(entered)
        let branch = cell(row, columns.branch)
        let normalizedEntity = ArabicText.normalize(entity)
        let localCandidate = iban.count == 15 && iban.utf8.allSatisfy { (48...57).contains($0) }
        let supported = normalizedEntity.contains(ArabicText.normalize("صندوق الاسكان")) || normalizedEntity.contains(ArabicText.normalize("الموارد المائية"))
        let account = SavedExecutionAccount(entity: entity, iban: "", branch: branch, swift: "")
        if localCandidate && supported && TransferRules.classify(account) == .anbar {
            result.accounts.append(ImportedExecutionAccount(entity: entity, iban: "", branch: branch,
                swift: cell(row, columns.swift).uppercased(), localAccount: iban))
            return
        }
        if let reason = Self.ibanProblem(iban) {
            result.invalidAccountDetails.append(InvalidExecutionAccount(
                location: tr("\(sheetName) · الصف \(Num.format(rowsRead))", "\(sheetName) · row \(rowsRead)"),
                entered: entered, reason: reason))
            return
        }
        result.accounts.append(ImportedExecutionAccount(entity: entity, iban: iban,
                                                       branch: branch, swift: cell(row, columns.swift).uppercased()))
    }

    private static func cleanIBAN(_ text: String) -> String {
        ArabicText.latinDigits(text).uppercased().filter { !$0.isWhitespace && $0 != "-" }
    }

    /// IBAN العراقي: طول 23 وحساب mod 97؛ يمنع قبول أرقام Excel المبتورة.
    private static func ibanProblem(_ iban: String) -> InvalidExecutionAccount.Reason? {
        if iban.isEmpty { return .empty }
        if !iban.hasPrefix("IQ") { return .missingPrefix }
        if iban.count != 23 { return .wrongLength(iban.count) }
        if !iban.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || (65...90).contains($0.value) }) { return .invalidCharacters }
        let shifted = String(iban.dropFirst(4)) + String(iban.prefix(4))
        var remainder = 0
        for c in shifted.uppercased().unicodeScalars {
            let value = c.value
            let digits = (65...90).contains(value) ? String(value - 55) : String(value - 48)
            for digit in digits.utf8 { remainder = (remainder * 10 + Int(digit - 48)) % 97 }
        }
        return remainder == 1 ? nil : .invalidChecksum
    }

    /// التعرّف قبل صافي الرواتب؛ الشهر والسنة داخل كل قيد وليسا شهر استيراد الملف.
    static func isSalaryTrustHeader(_ row: [String]) -> Bool {
        let headers = Set(row.map(ArabicText.matchKey))
        func has(_ aliases: String...) -> Bool { aliases.contains { headers.contains(ArabicText.matchKey($0)) } }
        guard has("الاسم الكامل", "الاسم"), has("صافي الراتب", "المبلغ") else { return false }
        let status = has("الحالة", "حالة الصرف"), date = has("تاريخ الصرف")
        // ملف الاستقطاعات السنوي قد يحتوي الشهر والسنة والحالة أيضاً.
        guard has("صافي الراتب") || date || has("ملاحظات4", "ملاحظات 4") else { return false }
        return (has("الشهر") && has("السنة") && (status || date || has("ملاحظات4", "ملاحظات 4"))) || (status && date)
    }

    /// بعد آخر صف: سبب عدم قبول الورقة إن لم يُقرأ منها شيء.
    func finish() {
        guard !result.hasSalaryTrust else { return }
        // المبالغ التي خانة اسمها فارغة تُحسب للجهة الأكثر ظهوراً في نفس العمود (مثل شركة عراق الجوال).
        for (fallback, names) in pairNames {
            guard let main = names.max(by: { $0.value < $1.value })?.key else { continue }
            for i in result.employees.indices {
                if let v = result.employees[i].items.removeValue(forKey: fallback) {
                    result.employees[i].items[main, default: 0] += v
                }
            }
        }
        guard result.employees.isEmpty, result.deductions.isEmpty, result.annualDeductions.isEmpty, result.accounts.isEmpty else { return }
        let sheet = sheetName.isEmpty ? tr("الورقة", "Sheet") : sheetName
        if rowsRead == 0 {
            return  // ورقة فارغة: لا داعي لذكرها
        }
        if accountHeaderFound {
            result.problems.append(tr("\(sheet): لم يُعثر على IBAN عراقي صالح؛ راجع الخانات المحفوظة كأرقام في Excel.",
                                      "\(sheet): no valid Iraqi IBAN; check cells stored as numbers in Excel."))
            return
        }
        if let headers = nameRowHeaders {
            let sample = headers.prefix(8).joined(separator: "، ")
            switch mode {
            case .employees: result.problems.append(tr("\(sheet): عناوين الرواتب موجودة لكن لا توجد أسماء تحتها.", "\(sheet): payroll headers found but no names under them."))
            case .deductions: result.problems.append(tr("\(sheet): عناوين الاستقطاعات موجودة لكن لا توجد صفوف صالحة تحتها.", "\(sheet): deduction headers found but no valid rows."))
            default: result.problems.append(tr("\(sheet): فيها عمود الاسم لكن لا يوجد عمود (صافي الراتب) ولا (المبلغ). العناوين الموجودة: \(sample)",
                                               "\(sheet): has a name column but no (net salary) or (amount) column. Headers: \(sample)"))
            }
        } else {
            result.problems.append(tr("\(sheet): لم يُعثر على عمود (الاسم) في أول ٢٠ صفاً.", "\(sheet): no (name) column in the first 20 rows."))
        }
    }

    private func cell(_ row: [String], _ col: Int?) -> String {
        guard let col, col < row.count else { return "" }
        return row[col].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// يبحث بترتيب المرادفات: التطابق التام أولاً ثم احتواء العنوان على الكلمة.
    private static func column(_ synonyms: [String], in headers: [String], used: inout Set<Int>, exactOnly: Bool = false) -> Int? {
        let synonyms = synonyms.map(ArabicText.normalize)
        for exact in exactOnly ? [true] : [true, false] {
            for synonym in synonyms {
                if let col = headers.indices.first(where: { col in
                    !used.contains(col) && !headers[col].isEmpty
                        && (exact ? headers[col] == synonym : headers[col].contains(synonym))
                }) {
                    used.insert(col)
                    return col
                }
            }
        }
        return nil
    }
}

// MARK: - قراءة XML

/// يربط اسم الورقة بمسارها الفعلي عبر علاقات المصنف، وليس بترتيب ملفات ZIP.
nonisolated final class WorkbookSheetNames: NSObject, XMLParserDelegate {
    private var sheetIDs: [(String, String)] = []
    private var paths: [String: String] = [:]
    private var readingRelationships = false
    private static let yearRegex = try? NSRegularExpression(pattern: "(?<![0-9])(?:19|20|21|22)[0-9]{2}(?![0-9])")

    static func years(in text: String) -> Set<Int> {
        let value = ArabicText.latinDigits(text)
        guard let re = yearRegex else { return [] }
        let range = NSRange(value.startIndex..., in: value)
        return Set(re.matches(in: value, range: range).compactMap { Range($0.range, in: value).flatMap { Int(value[$0]) } }.filter { (1900...2200).contains($0) })
    }

    static func read(archive: Archive, index: CheckedArchive.Index, directory: URL) throws -> [String: String] {
        let sheets = try ordered(archive: archive, index: index, directory: directory)
        return Dictionary(sheets.map { ($0.path, $0.name) }, uniquingKeysWith: { _, name in name })
    }

    static func ordered(archive: Archive, index: CheckedArchive.Index, directory: URL) throws -> [(path: String, name: String)] {
        guard let workbook = index["xl/workbook.xml"], let relations = index["xl/_rels/workbook.xml.rels"] else { return [] }
        let reader = WorkbookSheetNames()
        for (entry, isRelations) in [(workbook, false), (relations, true)] {
            let file = directory.appendingPathComponent(UUID().uuidString + ".xml")
            try CheckedArchive.write(entry, from: archive, to: file, limit: 2_000_000)
            defer { try? FileManager.default.removeItem(at: file) }
            guard let stream = InputStream(url: file) else { throw ImportError.cannotOpen("workbook.xml") }
            let parser = XMLParser(stream: stream)
            parser.shouldResolveExternalEntities = false
            reader.readingRelationships = isRelations
            parser.delegate = reader
            guard parser.parse() else { throw parser.parserError ?? ImportError.cannotOpen("workbook.xml") }
        }
        return reader.sheetIDs.compactMap { id, name in reader.paths[id].map { ($0, name) } }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        if !readingRelationships, localName(elementName) == "sheet", let id = attributes["r:id"], let name = attributes["name"] { sheetIDs.append((id, name)) }
        if readingRelationships, localName(elementName) == "Relationship", let id = attributes["Id"], let target = attributes["Target"] {
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            let normalized = (path as NSString).standardizingPath
            if normalized.hasPrefix("xl/worksheets/") { paths[id] = normalized }
        }
    }
}

private nonisolated func localName(_ qualified: String) -> Substring {
    qualified.split(separator: ":").last ?? Substring(qualified)
}

/// يقرأ xl/sharedStrings.xml: كل <si> نص واحد (قد يتكون من عدة <t>).
nonisolated final class SharedStringsReader: NSObject, XMLParserDelegate {
    private var strings: [String] = []
    private var current = ""
    private var inText = false
    private var cellBytes = 0
    private var storedBytes = 0
    private var overLimit = false
    private var phoneticDepth = 0

    static func read(_ file: URL) throws -> [String] {
        let reader = SharedStringsReader()
        guard let stream = InputStream(url: file) else { throw ImportError.cannotOpen("sharedStrings.xml") }
        let parser = XMLParser(stream: stream)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let parsed = parser.parse()
        guard !reader.overLimit else { throw CheckedArchive.Failure.tooLarge }
        guard parsed else { throw parser.parserError ?? ImportError.cannotOpen("sharedStrings.xml") }
        return reader.strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        switch localName(elementName) {
        case "si": current = ""; cellBytes = 0
        case "t": inText = phoneticDepth == 0
        case "rPh": phoneticDepth += 1                 // نص النطق الياباني، لا يدخل في القيمة
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch localName(elementName) {
        case "si":
            storedBytes += cellBytes + MemoryLayout<String>.stride
            guard storedBytes <= 160 * 1024 * 1024 else { overLimit = true; parser.abortParsing(); return }
            strings.append(current)
        case "t": inText = false
        case "rPh": phoneticDepth -= 1
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inText else { return }
        cellBytes += string.utf8.count
        guard cellBytes <= 4 * 32_767 else { overLimit = true; parser.abortParsing(); return }
        current += string
    }
}

/// يقرأ ورقة عمل ويستدعي onRow لكل صف (الأعمدة الفارغة تبقى نصاً فارغاً).
nonisolated final class WorksheetReader: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private let onRow: ([String]) -> Void
    private var transformCell: ((Int, String?, String) -> String)?
    private var row: [String] = []
    private var column = 0
    private var nextColumn = 0
    private var type: String?
    private var value = ""
    private var capturing = false
    private var valueBytes = 0
    /// موضع القراءة في الملف لحساب التقدّم.
    private var stream: InputStream?
    private var fileSize: Double = 1
    private var onProgress: ((Double) -> Void)?
    private var rowsRead = 0
    private var onRowNumber: ((Int) -> Void)?
    private var invalidCell = false

    private init(sharedStrings: [String], onRow: @escaping ([String]) -> Void) {
        self.sharedStrings = sharedStrings
        self.onRow = onRow
    }

    static func read(_ file: URL, sharedStrings: [String], onProgress: ((Double) -> Void)? = nil,
                     transformCell: ((Int, String?, String) -> String)? = nil,
                     onRowNumber: ((Int) -> Void)? = nil,
                     onRow: @escaping ([String]) -> Void) throws {
        let reader = WorksheetReader(sharedStrings: sharedStrings, onRow: onRow)
        guard let stream = InputStream(url: file) else { throw ImportError.cannotOpen("worksheet") }
        reader.stream = stream
        reader.onProgress = onProgress
        reader.transformCell = transformCell
        reader.onRowNumber = onRowNumber
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        reader.fileSize = max(1, (attributes?[.size] as? NSNumber)?.doubleValue ?? 1)
        let parser = XMLParser(stream: stream)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), !reader.invalidCell else { throw ImportError.cannotOpen("worksheet: invalid cell reference or shared string") }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        switch localName(elementName) {
        case "row":
            onRowNumber?(attributes["r"].flatMap(Int.init) ?? rowsRead + 1)
            row = []
            nextColumn = 0
        case "c":
            guard let parsed = attributes["r"].map(Self.columnIndex) ?? (nextColumn < 16_384 ? nextColumn : nil) else {
                invalidCell = true; parser.abortParsing(); return
            }
            column = parsed
            type = attributes["t"]
            value = ""
            valueBytes = 0
        case "v", "t":
            capturing = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch localName(elementName) {
        case "v", "t":
            capturing = false
        case "c":
            var text = value
            if type == "s" {
                guard let index = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)), sharedStrings.indices.contains(index) else {
                    invalidCell = true; parser.abortParsing(); return
                }
                text = sharedStrings[index]
            }
            if row.count <= column {
                row += Array(repeating: "", count: column - row.count + 1)
            }
            row[column] = transformCell?(column, type, text) ?? text
            nextColumn = column + 1
        case "row":
            onRow(row)
            rowsRead += 1
            if rowsRead % 400 == 0, let onProgress,
               let offset = (stream?.property(forKey: .fileCurrentOffsetKey) as? NSNumber)?.doubleValue {
                onProgress(min(1, offset / fileSize))
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard capturing else { return }
        valueBytes += string.utf8.count
        guard valueBytes <= 4 * 32_767 else { invalidCell = true; parser.abortParsing(); return }
        value += string
    }

    /// "A1" → 0، "B7" → 1، "AA3" → 26
    private static func columnIndex(_ reference: String) -> Int? {
        var index = 0, letters = 0
        for scalar in reference.unicodeScalars {
            guard (65...90).contains(scalar.value) || (97...122).contains(scalar.value) else { break }
            letters += 1
            guard letters <= 3 else { return nil }
            index = index * 26 + Int(scalar.value & 0xDF) - 64
            guard index <= 16_384 else { return nil }
        }
        guard index > 0, let row = Int(reference.dropFirst(letters)), (1...1_048_576).contains(row) else { return nil }
        return index - 1
    }
}
