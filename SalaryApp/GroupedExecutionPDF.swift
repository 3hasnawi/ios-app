import UIKit

extension GroupedExecutionBook {
    static func pdf(_ sections: [GroupedExecutionSection], title: String) async throws -> URL {
        guard !sections.isEmpty, sections.allSatisfy(\.matches) else { throw TransferIndividualPlan.Failure.mismatchedRows }
        return try await PDFWork.run {
            let sheets = sections.map { section in
                let s = ReportSheet.make(group: section.entity.group, rows: section.rows)
                return ReportSheet(header: s.header, title: title + " · " + s.title, columns: s.columns,
                                   rows: s.rows, amounts: s.amounts, entityDeduction: true, deductionList: true)
            }
            let layouts = try sheets.map(EntityDeductionPDF.prepare)
            let blocks = try EntityDeductionPDF.bookBlocks(layouts)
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
