import AppKit
import Foundation

let name = "اسم منتسب وهمي طويل يتضمن اسم الاب والجد واللقب للتحقق من التفاف النص"
let columns: [ReportSheet.Column] = [
    .init(title: "ت", width: 5, kind: .serial),
    .init(title: "الاسم الكامل", width: 50, kind: .text),
    .init(title: "تفاصيل", width: 60, kind: .text),
    .init(title: "المبلغ", width: 18, kind: .amount)
]
let rows = (1...70).map { [String($0), name, "بيانات وهمية", ""] }
let sheet = ReportSheet(header: "قيادة وهمية", title: "كشف تجريبي", columns: columns, rows: rows, amounts: Array(repeating: 100, count: rows.count))
let wide = try EntityDeductionPDF.prepare(sheet)
precondition(wide.page.width > wide.page.height)
precondition(wide.pages.count > 1)
precondition(wide.pages.flatMap(Array.init) == Array(0..<rows.count))
precondition(wide.rowHeights.contains { $0 > 24 })
var entity = sheet
entity.entityDeduction = true
let portrait = try EntityDeductionPDF.prepare(entity)
precondition(portrait.page.width < portrait.page.height)
precondition(portrait.pages.flatMap(Array.init) == Array(0..<rows.count))
let badTotal = ReportSheet(header: "رأس", title: "كشف", columns: [.init(title: "المبلغ", width: 12, kind: .amount)], rows: [[""]], amounts: [1])
do {
    _ = try EntityDeductionPDF.prepare(badTotal)
    fatalError("Missing total-label space was accepted")
} catch { }
var invalid = sheet
invalid.rows[0][1] = String(repeating: "حقل طويل ", count: 6000)
do {
    _ = try EntityDeductionPDF.prepare(invalid)
    fatalError("Oversized row was accepted")
} catch { }
print("Portrait and landscape report layout tests passed with fictional data")

let deductionColumns: [ReportSheet.Column] = [
    .init(title: "ت", width: 5, kind: .serial),
    .init(title: "الرتبة", width: 11, kind: .text),
    .init(title: "الاسم الكامل", width: 34, kind: .text),
    .init(title: "المبلغ", width: 14, kind: .amount),
    .init(title: "رقم وتاريخ الاضبارة", width: 32, kind: .text)
]
var compact = ReportSheet(header: "قيادة وهمية", title: "قائمة استقطاعات تجريبية", columns: deductionColumns,
    rows: [["1", "مفوض", "أحمد سامر محمود", "", "١٢٣ / ٢٠٢٦"]], amounts: [125000], entityDeduction: true, deductionList: true)
for column in deductionColumns {
    let font = EntityDeductionPDF.dataFont(column, sheet: compact)
    precondition(font.pointSize == 11.5 && font.fontName.lowercased().contains("bold"))
}
let compactLayout = try EntityDeductionPDF.prepare(compact)
precondition(compactLayout.rowHeights == [20])
compact.rows[0][4] = String(repeating: "إضبارة تجريبية طويلة ", count: 12)
let wrappedCompact = try EntityDeductionPDF.prepare(compact)
precondition(wrappedCompact.rowHeights[0] > 20)
var ordinary = compact
ordinary.deductionList = false
precondition(EntityDeductionPDF.dataFont(deductionColumns[1], sheet: ordinary).pointSize == 10.5)
precondition(EntityDeductionPDF.dataFont(deductionColumns[3], sheet: ordinary).pointSize == 11)
print("Deduction fields use bold 11.5 with 20-point single-line rows and complete multiline cells")

let healthRows = (1...85).map { [String($0), "موظف", name, "3500", "1"] }
let healthHeaders = ["ت", "الرتبة", "الاسم", "المبلغ", "عدد افراد الاسرة"]
let health = try HealthCarePDFLayout.make(title: "اشتراكات الرعاية الصحية", headers: healthHeaders, rows: healthRows, ratios: [7, 13, 42, 14, 17])
precondition(health.pages.count > 1)
precondition(health.pages.flatMap(Array.init) == Array(healthRows.indices))
precondition(health.heights.allSatisfy { $0 > 24 })
let blankHealth = try HealthCarePDFLayout.make(title: "رعاية", headers: healthHeaders, rows: [], ratios: [7, 13, 42, 14, 17])
precondition(blankHealth.pages.count == 1 && blankHealth.pages[0].isEmpty)
var tooLong = healthRows
 tooLong[0][2] = String(repeating: "اسم طويل ", count: 6000)
do {
    _ = try HealthCarePDFLayout.make(title: "رعاية", headers: healthHeaders, rows: tooLong, ratios: [7, 13, 42, 14, 17])
    fatalError("Oversized health row was accepted")
} catch { }
print("Health care layout wraps names and paginates all rows")

let shortAgency = ReportSheet(header: "قسم تجريبي", title: "جهة تجريبية", columns: deductionColumns,
    rows: [["1","رقيب","اسم وهمي","","101"]], amounts: [123], entityDeduction: true, deductionList: true)
let shortLayout = try EntityDeductionPDF.prepare(shortAgency)
let flow = try EntityDeductionPDF.bookBlocks([shortLayout, shortLayout, compactLayout])
precondition(flow.count >= 3 && flow[0].newPage && !flow[1].newPage && flow[1].top > flow[0].top)
precondition(flow.filter { $0.section == 2 }.flatMap { Array($0.range) } == Array(compact.rows.indices))

func deductionNames(_ count: Int) -> ReportSheet {
    ReportSheet(header: shortAgency.header, title: shortAgency.title, columns: deductionColumns,
                rows: Array(repeating: shortAgency.rows[0], count: count), amounts: Array(repeating: 1250, count: count),
                entityDeduction: true, deductionList: true)
}
let singlePage = try EntityDeductionPDF.prepare(deductionNames(35))
precondition(singlePage.pages == [0..<35] && singlePage.rowHeights.allSatisfy { $0 == 18 })
let twoPage = try EntityDeductionPDF.prepare(deductionNames(43))
precondition(twoPage.pages.count == 2 && twoPage.rowHeights.allSatisfy { $0 == 20 })
let (bookLayouts, bookPages) = try EntityDeductionPDF.prepareDeductionBook([deductionNames(15), deductionNames(15)])
precondition(bookPages.filter(\.newPage).count == 1 && bookLayouts.allSatisfy { $0.rowHeights.allSatisfy { $0 == 18 } })

let trustColumns: [ReportSheet.Column] = [
    .init(title: "ت", width: 5, kind: .serial), .init(title: "الرتبة", width: 13, kind: .text),
    .init(title: "الاسم الكامل", width: 30, kind: .text), .init(title: "المبلغ", width: 16, kind: .amount),
    .init(title: "محل العمل", width: 29, kind: .text)
]
func trustLayout(_ count: Int, fit: Bool, workplace: String = "شعبة وهمية") throws -> EntityDeductionPDF.Layout {
    let row = ["", "مفوض", "منتسب وهمي", "", workplace]
    let month = ReportSheet(header: "ترويسة وهمية", title: "كشف أمانات الرواتب", columns: trustColumns,
                            rows: Array(repeating: row, count: count), amounts: Array(repeating: 1250, count: count),
                            entityDeduction: true, fitMonthlyTrustRows: fit)
    return try EntityDeductionPDF.prepare(month)
}
let smallMonth = try trustLayout(8, fit: true)
let regularSmall = try trustLayout(8, fit: false)
precondition(smallMonth.rowHeights == regularSmall.rowHeights)
let denseMonth = try trustLayout(43, fit: true)
precondition(denseMonth.pages == [0..<43] && denseMonth.rowHeights.min()! >= 15)
let wrappedMonth = try trustLayout(43, fit: true, workplace: String(repeating: "قسم وشعبة تجريبية ", count: 18))
precondition(wrappedMonth.pages.count > 1 && wrappedMonth.pages.flatMap(Array.init) == Array(0..<43))
precondition(wrappedMonth.rowHeights.min()! > denseMonth.rowHeights.max()!)


let variedSheet = ReportSheet(header: "ترويسة وهمية", title: "كشف أمانات الرواتب", columns: trustColumns,
    rows: (1...43).map { i in ["", i.isMultiple(of: 3) ? "مفوض أول" : "رقيب", "منتسب تجريبي " + String(i), "",
                              i.isMultiple(of: 4) ? "مركز تجريبي" : "مديرية الشؤون الإدارية والمالية / قسم تجريبي"] },
    amounts: (1...43).map { Double(1_100_000 + $0) }, entityDeduction: true, fitMonthlyTrustRows: true)
let fittedMonth = try EntityDeductionPDF.prepare(variedSheet)
precondition(fittedMonth.pages == [0..<43])
precondition(fittedMonth.widths[4] > smallMonth.widths[4])
let workplaceFont = EntityDeductionPDF.dataFont(trustColumns[4], sheet: variedSheet)
for value in Set(variedSheet.rows.map { $0[4] }) {
    let lines = try EntityDeductionPDF.lines(value, width: fittedMonth.widths[4] - 8, font: workplaceFont)
    precondition(lines == 1)
}
precondition(EntityDeductionPDF.dataFont(trustColumns[1], sheet: variedSheet) == EntityDeductionPDF.dataFont(trustColumns[2], sheet: variedSheet))
