import UIKit

extension GroupedExecutionBook {
    static func file(_ sections: [GroupedExecutionSection], title: String, format: ExportFormat) async throws -> URL {
        guard !sections.isEmpty, sections.allSatisfy(\.matches) else { throw TransferIndividualPlan.Failure.mismatchedRows }
        return try await PDFWork.run {
            let sheets = sections.map { section in
                let s = ReportSheet.make(group: section.entity.group, rows: section.rows)
                if format == .excel {
                    var sheet = s
                    sheet.executionHeading = (title + " · قائمة استقطاعات " + section.entity.group.title, ReportSheet.easternDigits(section.entity.group.month), section.rows.count)
                    return sheet
                }
                return ReportSheet(header: s.header, title: title + " · " + s.title, columns: s.columns,
                                   rows: s.rows, amounts: s.amounts, entityDeduction: true, deductionList: true)
            }
            if format == .excel {
                let names = BulkExport.sheetNames(sections.map { $0.entity.group.title })
                return try ReportFiles.output(name: "تنفيذات مجمعة", format: .excel) {
                    try XLSXWriter.writeWorkbook(Array(zip(names, sheets)).map { (name: $0.0, sheet: $0.1) }, to: $0)
                }
            }
            let (layouts, blocks) = try EntityDeductionPDF.prepareDeductionBook(sheets)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("تنفيذات مجمعة.pdf")
            do {
                let renderer = UIGraphicsPDFRenderer(bounds: layouts[0].page)
                try renderer.writePDF(to: url) { context in
                    for block in blocks { autoreleasepool {
                        let layout = layouts[block.section]
                        if block.newPage { context.beginPage(withBounds: layout.page, pageInfo: [:]) }
                        EntityDeductionPDF.renderBlock(sheets[block.section], layout: layout, range: block.range, top: block.top, in: context)
                    } }
                }
                try PDFDecor.apply(to: url)
                return url
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }
}
