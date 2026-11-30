// Find ruled cells in the rendered grayscale page. OCR can then keep wrapped
// Arabic names together even when adjacent columns contain numbers.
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
                run = row[x] < 185 ? run + 3 : 0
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
                for sample in 0..<12 where pixels[(top + sample * (h - 1) / 11) * width + x] < 185 {
                    dark += 1
                }
                if dark >= 11 { append(x, to:&dividers) }
            }
            guard dividers.count >= 3 else { continue }
            for (left, right) in zip(dividers, dividers.dropFirst()) {
                let x = left.upperBound + 2, w = right.lowerBound - 1 - x
                guard w >= 32 else { continue }
                cells.append(Cell(x:x,y:top,width:w,height:h))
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
