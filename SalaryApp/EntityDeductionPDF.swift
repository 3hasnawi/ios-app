import UIKit
import CoreText

/// يقيس التفاف كل خلية قبل إنشاء الصفحات؛ كشف الجهة المفردة يبقى عمودياً.
nonisolated enum EntityDeductionPDF {
    struct Layout {
        let page: CGRect
        let topMargin: CGFloat
        let widths: [CGFloat]
        let positions: [CGFloat]
        let headerHeight: CGFloat
        let titleHeight: CGFloat
        let columnsHeight: CGFloat
        var rowHeights: [CGFloat]
        var pages: [Range<Int>]
        var smallRefundText = false
    }
    private static let refundGap: CGFloat = 12
    private static let margin: CGFloat = 28
    private static let nameFont = ReportFont.bold(11.5)
    private static let textFont = ReportFont.regular(10.5)
    private static let headingFont = ReportFont.bold(11)
    private static let amountFont = ReportFont.bold(11)

    static func dataFont(_ column: ReportSheet.Column, sheet: ReportSheet, smallRefundText: Bool = false) -> UIFont {
        if smallRefundText && column.kind == .text { return isName(column) ? ReportFont.bold(10) : ReportFont.regular(10) }
        if sheet.accountZeroLayout { return ReportFont.regular(8.5) }
        if sheet.deductionList || (sheet.fitMonthlyTrustRows && column.kind == .text &&
            ["الرتبة", "Rank", "الاسم الكامل", "Full name"].contains(column.title)) { return nameFont }
        switch column.kind {
        case .serial: return amountFont
        case .amount: return amountFont
        case .text: return isName(column) ? nameFont : textFont
        }
    }

    private static func isAccountIdentifier(_ column: Int, in sheet: ReportSheet) -> Bool {
        (sheet.accountZeroLayout && (column == 4 || column == 7)) || (sheet.refundBankCount > 0 && column == 3)
    }

    private static func invalid(_ message: String) -> NSError {
        NSError(domain: "EntityDeductionPDF", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    static func lines(_ text: String, width: CGFloat, font: UIFont) throws -> Int {
        guard width > 1 else { throw invalid("أحد أعمدة الكشف أضيق من أن يحتوي البيانات.") }
        guard !text.isEmpty else { return 1 }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, NSAttributedString.Key(kCTParagraphStyleAttributeName as String): PDFText.rtl]
        let value = NSAttributedString(string: text, attributes: attrs)
        let setter = CTTypesetterCreateWithAttributedString(value)
        var position = 0, count = 0
        while position < value.length {
            let length = CTTypesetterSuggestLineBreak(setter, position, Double(width))
            guard length > 0, length <= value.length - position else { throw invalid("تعذّر تنسيق نص في كشف الاستقطاعات؛ صدّر Excel.") }
            let line = CTTypesetterCreateLine(setter, CFRange(location: position, length: length))
            guard CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line) <= Double(width) + 0.5 else {
                throw invalid("تعذّر احتواء نص في كشف الاستقطاعات؛ صدّر Excel.")
            }
            position += length; count += 1
        }
        return count
    }
    private static func money(_ value: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "en_US"); f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }
    private static func isName(_ column: ReportSheet.Column) -> Bool { column.title.contains("الاسم") || column.title.hasPrefix("اسم") }

    /// Measure the same shaped text and fonts used to print the monthly statement.
    private static func monthlyWidths(_ sheet: ReportSheet, tableWidth: CGFloat) throws -> [CGFloat] {
        func width(_ value: String, _ font: UIFont) -> CGFloat {
            let text = NSAttributedString(string: value, attributes: [
                .font: font, NSAttributedString.Key(kCTParagraphStyleAttributeName as String): PDFText.rtl
            ])
            let line = CTLineCreateWithAttributedString(text)
            return ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))) + 9
        }
        var widths = sheet.columns.map { width($0.title, headingFont) }
        var typical = widths, longest = widths
        let textColumns = widths.indices.filter { sheet.columns[$0].kind == .text }
        for (c, column) in sheet.columns.enumerated() {
            let font = dataFont(column, sheet: sheet)
            switch column.kind {
            case .serial: widths[c] = max(widths[c], width(String(max(sheet.rows.count, 1)), font))
            case .amount:
                widths[c] = max(widths[c], width(money(sheet.amounts.max() ?? 0), font),
                                width(money(sheet.total), ReportFont.bold(11.5)))
            case .text:
                var measured: [String: CGFloat] = [:]
                var samples: [CGFloat] = []
                for (index, row) in sheet.rows.enumerated() {
                    if index.isMultiple(of: 256) { try Task.checkCancellation() }
                    let value = row[c]
                    let sample = measured[value] ?? width(value, font)
                    measured[value] = sample
                    samples.append(sample)
                }
                samples.sort()
                if let last = samples.last {
                    typical[c] = max(widths[c], samples[(samples.count - 1) * 9 / 10])
                    longest[c] = max(widths[c], last)
                }
            }
        }
        // Fit ordinary rows first so that one exceptional value cannot crowd every other column.
        var remaining = tableWidth - widths.reduce(0, +)
        guard remaining >= 0 else { throw invalid("لا تتسع عناوين الكشف ومبالغه داخل الصفحة العمودية.") }
        for target in [typical, longest] {
            let need = textColumns.reduce(CGFloat.zero) { $0 + max(0, target[$1] - widths[$1]) }
            guard need > 0 else { continue }
            let fraction = min(1, remaining / need)
            for c in textColumns { widths[c] += max(0, target[c] - widths[c]) * fraction }
            remaining = max(0, remaining - need)
        }
        if let widest = textColumns.max(by: { sheet.columns[$0].width < sheet.columns[$1].width }) {
            widths[widest] += remaining
        }
        return widths
    }

    static func prepare(_ sheet: ReportSheet, forContinuousBook: Bool = false, smallRefundText: Bool = false) throws -> Layout {
        guard !sheet.columns.isEmpty, sheet.rows.count == sheet.amounts.count,
              sheet.rows.allSatisfy({ $0.count == sheet.columns.count }), sheet.amounts.allSatisfy({ $0.isFinite }), sheet.total.isFinite,
              (sheet.columns.filter({ $0.kind == .amount }).count == 1 || (!sheet.showTotal && sheet.columns.allSatisfy { $0.kind != .amount })),
              !sheet.showTotal || sheet.amountColumn > 0 else {
            throw invalid("بيانات الكشف غير مكتملة.")
        }
        let scale:CGFloat = sheet.contractStatistics ? max(1,CGFloat(sheet.columns.count)/7) : 1
        let page = sheet.landscape ? CGRect(x: 0, y: 0, width: 842*scale, height: 595*scale) : CGRect(x: 0, y: 0, width: 595, height: 842)
        let bottom = page.height - margin - 18
        let compact = sheet.executionHeading != nil || sheet.auditLayout
        let side: CGFloat = compact ? 13 * 72 / 25.4 : margin
        let top: CGFloat = compact ? 12 * 72 / 25.4 : margin
        let tableWidth = page.width - side * 2
        let proportions: [CGFloat]?
        switch (sheet.executionHeading != nil, sheet.columns.count) {
        case (true, 5): proportions = sheet.entityDeduction ? [5, 14, 33, 17, 31] : [6, 15, 34, 18, 27]
        case (true, 4): proportions = sheet.executionSummary ? [6, 48, 21, 25] : [6, 20, 50, 24]
        default: proportions = nil
        }
        let widths = sheet.fitMonthlyTrustRows ? try monthlyWidths(sheet, tableWidth: tableWidth) : PDFReportWriter.columnWidths(sheet, tableWidth: tableWidth, proportions: proportions)
        guard widths.count == sheet.columns.count, widths.allSatisfy({ $0.isFinite && $0 > 8 }),
              abs(widths.reduce(0, +) - tableWidth) <= 1 else {
            throw invalid("لا تتسع أعمدة الكشف داخل صفحة A4؛ صدّر Excel.")
        }
        var right = page.width - side
        let positions = widths.map { width -> CGFloat in right -= width; return right }
        let headerFont = ReportFont.bold(compact ? 10 : 14), titleFont = ReportFont.bold(compact ? 18 : 14)
        let headerHeight = max(24, ceil(CGFloat(try lines(sheet.header, width: tableWidth - 8, font: headerFont)) * headerFont.lineHeight + 4))
        let monthWidth = sheet.executionHeading != nil ? tableWidth * 0.25 : 0
        let titleLines = try lines(sheet.executionHeading?.title ?? sheet.title, width: tableWidth - monthWidth - 8, font: titleFont)
        var titleHeight = max(30, ceil(CGFloat(titleLines) * titleFont.lineHeight + 8))
        if let heading = sheet.executionHeading {
            let monthFont = ReportFont.bold(10)
            let monthLines = try lines(heading.month, width: monthWidth - 8, font: monthFont)
            titleHeight = max(titleHeight, ceil(CGFloat(monthLines) * monthFont.lineHeight + 8))
        }
        let headingFont = sheet.accountZeroLayout ? ReportFont.bold(8.5) : Self.headingFont
        let columnsLines = sheet.fitMonthlyTrustRows ? 1 : try sheet.columns.indices.map { try lines(sheet.columns[$0].title, width: widths[$0] - 8, font: headingFont) }.max() ?? 1
        let columnsHeight = sheet.comparisonYears.isEmpty ? max(24, ceil(CGFloat(columnsLines) * headingFont.lineHeight + 6)) : 48
        let tableTop = top + headerHeight + titleHeight + columnsHeight
        let room = bottom - tableTop
        guard room > 48 else { throw invalid("عنوان الكشف طويل جداً لصفحة A4.") }
        let textHeights: [CGFloat] = try sheet.rows.enumerated().map { index, row in
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            if sheet.refundDivider(index) { return columnsHeight + refundGap - 8 }
            var height: CGFloat = 0
            for c in sheet.columns.indices {
                let column = sheet.columns[c]
                let value: String = switch column.kind { case .serial: String(sheet.serialNumber(index)); case .amount: index < sheet.refundBankCount ? row[c] : money(sheet.amounts[index]); case .text: row[c] }
                let font = dataFont(column, sheet: sheet, smallRefundText: smallRefundText)
                if sheet.bankComparison && c >= 2, let split = value.lastIndex(of: "\n") {
                    let bankLines = try lines(String(value[..<split]), width: widths[c] - 8, font: font)
                    height = max(height, ceil(CGFloat(bankLines) * font.lineHeight + ReportFont.bold(10).lineHeight))
                    continue
                }
                let count = sheet.fitMonthlyTrustRows || isAccountIdentifier(c, in: sheet) ? 1 : try lines(value, width: widths[c] - 8, font: font)
                if column.kind != .text && count > 1 { throw invalid("مبلغ أو تسلسل لا يتسع في الكشف؛ صدّر Excel.") }
                height = max(height, ceil(CGFloat(count) * font.lineHeight))
            }
            return height
        }
        let totalHeight = sheet.showTotal ? columnsHeight : 0
        var rowHeights = textHeights.map { max(sheet.deductionList ? 20 : 24, $0 + (sheet.deductionList ? 4 : 8)) }
        if sheet.refundBankCount > 0 && rowHeights.reduce(0, +) + totalHeight > room {
            for i in rowHeights.indices where !sheet.refundDivider(i) {
                rowHeights[i] = max(16, textHeights[i] + 2)
            }
            if !smallRefundText && rowHeights.reduce(0, +) + totalHeight > room {
                return try prepare(sheet, forContinuousBook: forContinuousBook, smallRefundText: true)
            }
        }
        if sheet.fitMonthlyTrustRows {
            // نختار أوسع تباعد يتّسع للمجموع، مع إبقاء كل قيد بسطر واحد.
            for reduction in 1...9 {
                if rowHeights.reduce(0, +) + totalHeight <= room { break }
                rowHeights = textHeights.map { max(24 - CGFloat(reduction), $0 + CGFloat(max(1, 8 - reduction))) }
            }
        }
        if !sheet.fitMonthlyTrustRows, sheet.showTotal, sheet.columns.indices.contains(sheet.amountColumn),
           try lines(money(sheet.total), width: widths[sheet.amountColumn] - 8, font: ReportFont.bold(11.5)) > 1 {
            throw invalid("مجموع الكشف لا يتسع في الصفحة؛ صدّر Excel.")
        }
        var layout = Layout(page: page, topMargin: top, widths: widths, positions: positions, headerHeight: headerHeight, titleHeight: titleHeight,
                      columnsHeight: columnsHeight, rowHeights: rowHeights, pages: [])
        if sheet.contractStatistics {
            layout.pages=[0..<sheet.rows.count]
            return layout
        }
        layout.smallRefundText = smallRefundText
        layout.pages = try pageRanges(rowHeights, room: room, totalHeight: totalHeight, embeddedTotal: sheet.highlightLastRow, divider: sheet.refundBankCount)
        if sheet.deductionList && !forContinuousBook && layout.pages.count > 1 {
            let compact = try compactDeductionLayout(layout, totalHeight: totalHeight, embeddedTotal: sheet.highlightLastRow)
            if compact.pages.count < layout.pages.count { return compact }
        }
        return layout
    }

    static func compactDeductionLayout(_ layout: Layout, totalHeight: CGFloat, embeddedTotal: Bool = false) throws -> Layout {
        var compact = layout
        // ننقص الحشوة فقط؛ ارتفاع الأسطر المقاسة وحجم الخط محفوظان.
        compact.rowHeights = layout.rowHeights.map { $0 - 2 }
        let room = layout.page.height - margin - layout.topMargin - 18 - layout.headerHeight - layout.titleHeight - layout.columnsHeight
        compact.pages = try pageRanges(compact.rowHeights, room: room, totalHeight: totalHeight, embeddedTotal: embeddedTotal)
        return compact
    }

    static func pageRanges(_ rowHeights: [CGFloat], room: CGFloat, totalHeight: CGFloat, embeddedTotal: Bool = false, divider: Int = 0) throws -> [Range<Int>] {
        // نحجز المجموع مع آخر قيد فقط، سواء أكان صفاً ضمن البيانات أم تذييلاً مستقلاً.
        var pages: [Range<Int>] = []
        var start = 0, index = 0
        var used: CGFloat = 0
        while index < rowHeights.count {
            let pair = (embeddedTotal && index == rowHeights.count - 2) || (divider > 0 && index == divider && index + 1 < rowHeights.count)
            let next = index + (pair ? 2 : 1)
            let height = rowHeights[index] + (pair ? rowHeights[index + 1] : 0)
            let needed = height + (next == rowHeights.count ? totalHeight : 0)
            guard needed <= room else { throw invalid("أحد صفوف الكشف أو مجموعه أطول من الصفحة؛ صدّر Excel.") }
            if used + needed > room {
                pages.append(start..<index)
                start = index
                used = 0
            }
            used += height
            index = next
        }
        pages.append(start..<index)
        return pages
    }

    struct BookBlock {
        let section: Int
        let range: Range<Int>
        let top: CGFloat
        let newPage: Bool
    }

    static func prepareDeductionBook(_ sheets: [ReportSheet]) throws -> ([Layout], [BookBlock]) {
        var layouts = try sheets.map { try prepare($0, forContinuousBook: true) }
        var blocks = try bookBlocks(layouts)
        let pageCount = blocks.filter(\.newPage).count
        if pageCount > 1 {
            let compact = try layouts.map { try compactDeductionLayout($0, totalHeight: $0.columnsHeight) }
            let candidate = try bookBlocks(compact)
            if candidate.filter(\.newPage).count < pageCount {
                layouts = compact
                blocks = candidate
            }
        }
        return (layouts, blocks)
    }

    /// Keep each agency total with its last member. A short section shares the preceding page.
    static func bookBlocks(_ layouts: [Layout]) throws -> [BookBlock] {
        var blocks: [BookBlock] = []
        var y = margin
        for (section, layout) in layouts.enumerated() {
            let heights = layout.rowHeights
            let header = layout.headerHeight + layout.titleHeight + layout.columnsHeight
            let bottom = layout.page.height - margin - 18
            var start = 0
            while start < heights.count {
                try Task.checkCancellation()
                let first = header + heights[start] + (start == heights.count - 1 ? layout.columnsHeight : 0)
                guard first <= bottom - margin else { throw invalid("أحد صفوف الكشف أطول من الصفحة.") }
                if y + first > bottom { y = margin }
                var used = header, end = start
                while end < heights.count {
                    let next = heights[end] + (end == heights.count - 1 ? layout.columnsHeight : 0)
                    guard y + used + next <= bottom else { break }
                    used += next
                    end += 1
                }
                guard end > start else { throw invalid("تعذّر احتواء سطر الكشف.") }
                blocks.append(BookBlock(section: section, range: start..<end, top: y, newPage: y == margin))
                y = end < heights.count ? margin : y + used + 8
                start = end
            }
        }
        return blocks
    }

    static func render(_ sheet: ReportSheet, layout: Layout, in context: UIGraphicsPDFRendererContext) {
        for range in layout.pages { autoreleasepool {
            let bounds=sheet.contractStatistics ? CGRect(x:0,y:0,width:842,height:595) : layout.page
            context.beginPage(withBounds: bounds, pageInfo: [:])
            if sheet.contractStatistics {
                let height=layout.topMargin+layout.headerHeight+layout.titleHeight+layout.columnsHeight+layout.rowHeights.reduce(0,+)+48
                let scale=min(bounds.width/layout.page.width,bounds.height/height)
                context.cgContext.translateBy(x:(bounds.width-layout.page.width*scale)/2,y:0)
                context.cgContext.scaleBy(x:scale,y:scale)
            }
            renderBlock(sheet, layout: layout, range: range, top: layout.topMargin, in: context)
        } }
    }

    private static func drawIdentifier(_ value: String, in rect: CGRect, font: UIFont, context: CGContext) {
        guard !value.isEmpty else { return }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.black.cgColor
        ]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard width > 0 else { return }
        let scale = min(1, rect.width / width)
        context.saveGState()
        context.translateBy(x: rect.maxX - width * scale, y: rect.midY - font.lineHeight / 2 + font.ascender)
        context.scaleBy(x: scale, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
        context.textMatrix = .identity
    }

    static func renderBlock(_ sheet: ReportSheet, layout: Layout, range: Range<Int>,
                            top: CGFloat, in context: UIGraphicsPDFRendererContext) {
        let page = layout.page
        let compact = sheet.executionHeading != nil || sheet.auditLayout
        let dark = UIColor(red: 0.12, green: 0.31, blue: 0.47, alpha: 1)
        let light = compact ? UIColor(red: 0.894, green: 0.933, blue: 0.914, alpha: 1) : UIColor(red: 0.87, green: 0.92, blue: 0.97, alpha: 1)
        let line = compact ? UIColor(red: 0.29, green: 0.384, blue: 0.349, alpha: 1) : UIColor(red: 0.61, green: 0.72, blue: 0.83, alpha: 1)
        let borderWidth = ReportTableStyle.borderWidth
        let zebra = compact ? UIColor(red: 0.965, green: 0.973, blue: 0.969, alpha: 1) : UIColor(red: 243/255, green: 247/255, blue: 251/255, alpha: 1)
        let tableWidth = layout.widths.reduce(0, +)
        let side = (page.width - tableWidth) / 2
        func cell(_ c: Int, _ y: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: layout.positions[c], y: y, width: layout.widths[c], height: height) }
        func text(_ value: String, _ rect: CGRect, _ font: UIFont, _ color: UIColor = .black, _ alignment: NSTextAlignment = .center, wrap: Bool = false) {
            let box = rect.insetBy(dx: 4, dy: 0)
            if sheet.fitMonthlyTrustRows && !wrap {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
                    .font: font, .foregroundColor: color, NSAttributedString.Key(kCTParagraphStyleAttributeName as String): PDFText.rtl
                ]))
                let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                let scale = min(1, (box.width - 0.5) / max(1, width))
                cg.saveGState()
                cg.translateBy(x: alignment == .right ? box.maxX - width * scale : box.midX - width * scale / 2, y: box.midY)
                cg.scaleBy(x: scale, y: -min(1, max(0.78, scale)))
                cg.textMatrix = .identity
                cg.textPosition = CGPoint(x: 0, y: -(font.ascender + font.descender) / 2)
                CTLineDraw(line, cg)
                cg.restoreGState()
                return
            }
            PDFText.draw(value, in: box, font: font, color: color, align: alignment, wrap: wrap)
        }
        let cg = context.cgContext
        let org = CGRect(x: side, y: top, width: tableWidth, height: layout.headerHeight)
        let title = CGRect(x: side, y: org.maxY, width: tableWidth, height: layout.titleHeight)
        if let heading = sheet.executionHeading {
            text(sheet.header, org, ReportFont.bold(10), .black, .right, wrap: true)
            line.setFill(); cg.fill(CGRect(x: side, y: org.maxY - 1, width: tableWidth, height: 1))
            let (month, name) = title.divided(atDistance: tableWidth * 0.25, from: .minXEdge)
            text(heading.title, name, ReportFont.bold(18), .black, .right, wrap: true)
            text(heading.month, month, ReportFont.bold(10), .black, .left, wrap: true)
        } else if sheet.auditLayout {
            text(sheet.header, org, ReportFont.bold(10), .black, .right, wrap: true)
            line.setFill(); cg.fill(CGRect(x: side, y: org.maxY - 1, width: tableWidth, height: 1))
            text(sheet.title, title, ReportFont.bold(18), .black, .right, wrap: true)
        } else {
            text(sheet.header, org, ReportFont.bold(14), wrap: true)
            dark.setFill(); cg.fill(title); text(sheet.title, title, ReportFont.bold(14), .white, wrap: true)
        }
        let columnsY = title.maxY
        func heading(_ rect:CGRect,_ label:String) {
            light.setFill();cg.fill(rect);line.setStroke();cg.stroke(rect,width:borderWidth)
            text(label,rect,sheet.accountZeroLayout ? ReportFont.bold(8.5) : headingFont,wrap: !sheet.fitMonthlyTrustRows)
        }
        for c in sheet.columns.indices {
            if sheet.comparisonYears.isEmpty || c==0 {
                heading(cell(c,columnsY,layout.columnsHeight),range.lowerBound < sheet.refundBankCount ? sheet.refundHeadings[c] : sheet.columns[c].title)
            }else{
                let half=layout.columnsHeight/2
                if !c.isMultiple(of:2) {
                    let band=cell(c,columnsY,half).union(cell(c+1,columnsY,half))
                    heading(band,String(sheet.comparisonYears[(c-1)/2]))
                }
                heading(cell(c,columnsY+half,half),c.isMultiple(of:2) ? "المسدّد ١٧٪" : "عدد العقود")
            }
        }
        var y = columnsY + layout.columnsHeight
        for index in range {
            let height = layout.rowHeights[index]
            if sheet.refundDivider(index) {
                if index != range.lowerBound {
                    for c in sheet.columns.indices { heading(cell(c,y + refundGap,height - refundGap),sheet.columns[c].title) }
                    y += height
                }
                continue
            }
            for c in sheet.columns.indices {
                let rect = cell(c, y, height)
                if sheet.highlightLastRow && index == sheet.rows.count - 1 { light.setFill(); cg.fill(rect) }
                else if sheet.serialNumber(index).isMultiple(of: 2) { zebra.setFill(); cg.fill(rect) }
                line.setStroke(); cg.stroke(rect, width: borderWidth)
                switch sheet.columns[c].kind {
                case .serial: text(sheet.contractRoster ? sheet.rows[index][c] : String(sheet.serialNumber(index)), rect, dataFont(sheet.columns[c], sheet: sheet))
                case .amount: text(index < sheet.refundBankCount ? sheet.rows[index][c] : money(sheet.amounts[index]), rect, dataFont(sheet.columns[c], sheet: sheet))
                case .text:
                    let value = sheet.rows[index][c]
                    let font = dataFont(sheet.columns[c], sheet: sheet, smallRefundText: layout.smallRefundText)
                    if sheet.bankComparison && c >= 2, let split = value.lastIndex(of: "\n") {
                        let ibanFont = ReportFont.bold(10)
                        let bottom = rect.maxY - ibanFont.lineHeight - 2
                        text(String(value[..<split]), CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: bottom-rect.minY), font, .black, .right, wrap: true)
                        drawIdentifier(String(value[value.index(after: split)...]), in: CGRect(x: rect.minX+4, y: bottom, width: rect.width-8, height: ibanFont.lineHeight), font: ibanFont, context: cg)
                    } else if isAccountIdentifier(c, in: sheet) {
                        drawIdentifier(value, in: rect.insetBy(dx: 2, dy: 0), font: font, context: cg)
                    } else {
                        text(value, rect, font, .black, .right, wrap: !sheet.fitMonthlyTrustRows)
                    }
                }
            }
            y += height
        }
        if sheet.contractStatistics {
            text("من القوائم المعتمدة بعد التسوية · العدد مجموع الاشتراكات الشهرية · الشرطة تعني أن البيانات غير متاحة",
                 CGRect(x:side,y:y+5,width:tableWidth,height:22),ReportFont.regular(9),.black,.right)
        }
        if range.upperBound == sheet.rows.count, sheet.showTotal, sheet.amountColumn > 0 {
            let amount = sheet.amountColumn
            let summary = sheet.executionSummary
            let labelEnd = summary ? amount - 1 : amount
            let label = (0..<labelEnd).map { cell($0, y, layout.columnsHeight) }.reduce(CGRect.null) { $0.union($1) }
            for c in sheet.columns.indices { light.setFill(); cg.fill(cell(c, y, layout.columnsHeight)) }
            line.setStroke(); cg.stroke(label, width: borderWidth)
            for c in labelEnd..<sheet.columns.count { cg.stroke(cell(c, y, layout.columnsHeight), width: borderWidth) }
            if let heading = sheet.executionHeading {
                text(summary ? "المجموع الكلي" : "مجموع الاستقطاعات", label, ReportFont.bold(11.5), .black, .right)
                if summary {
                    text(String(heading.count), cell(amount - 1, y, layout.columnsHeight), ReportFont.bold(11.5))
                }
            } else {
                text("المجموع", label, ReportFont.bold(11.5))
            }
            text(money(sheet.total), cell(amount, y, layout.columnsHeight), ReportFont.bold(11.5))
        }
    }
}
