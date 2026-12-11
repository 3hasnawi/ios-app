import UIKit

nonisolated enum CommandDeductionPDF {
    static let page = CGRect(x: 0, y: 0, width: 841.68, height: 595.2)

    static var headers: [String] {
        ["ت", "نوع الاستقطاع"] + FundReport.categories.map(\.name) + ["مجموع التسديد الشهري"]
    }

    static func rates(_ kind: CommandDeduction) -> [Int64] {
        kind == .fund ? FundReport.categories.map { Int64($0.rate) } : [4000, 2000, 2000, 0]
    }

    static func render(month: String, amounts: [CommandDeduction: Int64], in context: UIGraphicsPDFRendererContext) {
        context.beginPage(withBounds: page, pageInfo: [:])
        let cg = context.cgContext
        let margin: CGFloat = 13 * 72 / 25.4
        let width = page.width - 2 * margin
        let right = page.width - margin
        let top: CGFloat = 12 * 72 / 25.4
        let rowHeight: CGFloat = 24
        let widths: [CGFloat] = [6, 40, 12, 12, 12, 12, 24].map { width * $0 / 118 }
        let ink = UIColor(red: 0.094, green: 0.161, blue: 0.137, alpha: 1)
        let line = UIColor(red: 0.29, green: 0.384, blue: 0.349, alpha: 1)
        let heading = UIColor(red: 0.894, green: 0.933, blue: 0.914, alpha: 1)
        let stripe = UIColor(red: 0.965, green: 0.973, blue: 0.969, alpha: 1)
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ar_IQ@numbers=arab")
        formatter.numberStyle = .decimal
        func number(_ value: Int64) -> String {
            formatter.string(from: NSNumber(value: value)) ?? ReportSheet.easternDigits(String(value))
        }
        // نقيس عرض الحروف الفعلي حتى تبقى أسماء المديريات الطويلة داخل الخلية.
        func draw(_ value: String, in rect: CGRect, size: CGFloat = 11.5, align: NSTextAlignment = .center) {
            let inset = rect.insetBy(dx: 4, dy: 0)
            let font = ReportFont.bold(size)
            let measured = (value as NSString).size(withAttributes: [.font: font]).width
            let fitted = measured > inset.width ? ReportFont.bold(size * inset.width / measured) : font
            PDFText.draw(value, in: inset, font: fitted, color: ink, align: align)
        }
        draw("قيادة شرطة محافظة الانبار / قسم الحسابات", in: CGRect(x: margin, y: top, width: width, height: 18), size: 10, align: .right)
        cg.setFillColor(line.cgColor)
        cg.fill(CGRect(x: margin, y: top + 19, width: width, height: 1.5))
        draw("كشف استقطاعات القيادة", in: CGRect(x: margin + width * 0.38, y: top + 22, width: width * 0.62, height: 34), size: 18, align: .right)
        draw(ReportSheet.easternDigits(month), in: CGRect(x: margin, y: top + 22, width: width * 0.38, height: 34), size: 10, align: .left)

        func cell(_ value: String, row: Int, column: Int, span: Int = 1) {
            let end = column + span
            let rect = CGRect(x: right - widths.prefix(end).reduce(0, +), y: top + 58 + CGFloat(row) * rowHeight,
                              width: widths[column..<end].reduce(0, +), height: rowHeight)
            cg.setFillColor((row == 0 ? heading : row.isMultiple(of: 2) ? stripe : UIColor.white).cgColor)
            cg.fill(rect)
            cg.setStrokeColor(line.cgColor)
            cg.stroke(rect, width: ReportTableStyle.borderWidth)
            draw(value, in: rect, align: row > 0 && column == 1 ? .right : .center)
        }
        for (i, header) in headers.enumerated() { cell(header, row: 0, column: i) }
        for (i, kind) in CommandDeduction.allCases.enumerated() {
            let row = i + 1
            cell(String(row), row: row, column: 0)
            cell(kind.title, row: row, column: 1)
            if kind == .health {
                cell("لكل فرد بالعائلة " + number(Int64(HealthCareReport.perMember)), row: row, column: 2, span: 4)
            } else {
                let rates = Self.rates(kind)
                for (index, rate) in rates.enumerated() { cell(number(rate), row: row, column: index + 2) }
            }
            cell(amounts[kind].map(number) ?? "—", row: row, column: 6)
        }
    }
}
