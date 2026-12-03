// تفصل خطوط الصفوف خلايا الجدول، وتفصل المساحة البيضاء أعمدة النماذج المفتوحة الجوانب.
nonisolated enum ArchiveTableCells {
    struct Cell {
        let x: Int, y: Int, width: Int, height: Int
    }

    static func find(in pixels: UnsafePointer<UInt8>, width: Int, height: Int) throws -> [Cell] {
        guard width >= 40, height >= 32 else { return [] }
        var rules: [ClosedRange<Int>] = []
        for y in 0..<height {
            if y.isMultiple(of:64) { try Task.checkCancellation() }
            let row = pixels.advanced(by:y * width)
            var run = 0
            for x in stride(from:0,to:width,by:3) {
                run = row[x] < 232 ? run + 3 : 0
                if run >= width / 5 {
                    append(y, to:&rules)
                    break
                }
            }
        }

        var cells: [Cell] = []
        for (upper, lower) in zip(rules, rules.dropFirst()) {
            let top = upper.upperBound + 2, bottom = lower.lowerBound - 1
            let h = bottom - top
            guard h >= 14 else { continue }
            try Task.checkCancellation()
            var dividers: [ClosedRange<Int>] = []
            for x in 0..<width {
                var dark = 0
                for sample in 0..<12 where pixels[(top + sample * (h - 1) / 11) * width + x] < 232 {
                    dark += 1
                }
                if dark >= 11 { append(x, to:&dividers) }
            }
            var spans: [ClosedRange<Int>] = []
            if dividers.count >= 3 {
                for (left, right) in zip(dividers, dividers.dropFirst()) where right.lowerBound - left.upperBound >= 34 {
                    spans.append((left.upperBound + 2)...(right.lowerBound - 2))
                }
            } else {
                // الفاصل بين أعمدة الدفعة أوسع من المسافة بين كلمات الاسم الواحد.
                var start: Int?, last = 0
                for x in 0..<width where (top..<bottom).contains(where:{ pixels[$0 * width + x] < 185 }) {
                    if let first = start, x - last > max(32, width / 30) {
                        spans.append(first...last)
                        start = nil
                    }
                    if start == nil { start = x }
                    last = x
                }
                if let start { spans.append(start...last) }
                guard spans.count >= 2 else { continue }
            }
            for span in spans {
                var left = span.upperBound, right = span.lowerBound, first = bottom, last = top
                for y in top..<bottom {
                    let row = pixels.advanced(by:y * width)
                    for x in span where row[x] < 185 {
                        left = min(left,x); right = max(right,x)
                        first = min(first,y); last = max(last,y)
                    }
                }
                guard right - left >= 2, last - first >= 3 else { continue }
                let x = max(0, left - 6), y = max(top, first - 6)
                cells.append(Cell(x:x,y:y,width:min(width,right + 7) - x,height:min(bottom,last + 7) - y))
            }
        }
        return cells
    }

    private static func append(_ offset: Int, to bands: inout [ClosedRange<Int>]) {
        if let last = bands.last, last.upperBound + 1 == offset {
            bands[bands.count - 1] = last.lowerBound...offset
        } else {
            bands.append(offset...offset)
        }
    }
}
