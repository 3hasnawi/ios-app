import Foundation
import ZIPFoundation

nonisolated enum ContractWorkbook {
    static func read(_ url: URL, year: Int) throws -> [String:[ContractArchive.Row]] {
        func invalid(_ detail: String) -> NSError {
            NSError(domain:"ContractWorkbook",code:1,userInfo:[NSLocalizedDescriptionKey:detail])
        }
        guard ContractArchive.importYears.contains(year) else { throw invalid("اختر إحدى سنوات استيراد العقود.") }
        let expectedMonths = ContractArchive.months(in: year)
        let requirement = year == 2023 ? "يلزم ملف 2023 بورقتي 11 و12 وبيانات عقود." : "يلزم ملف سنة كاملة بأوراق من 1 إلى 12 وبيانات عقود."
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 32*1024*1024 else { throw CheckedArchive.Failure.tooLarge }
        let archive = try Archive(url: url, accessMode: .read)
        let index = try CheckedArchive.Index(archive)
        _ = try CheckedArchive.total(index.entries, limit: 128*1024*1024)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func extract(_ entry: Entry) throws -> URL {
            let file = dir.appendingPathComponent(UUID().uuidString)
            try CheckedArchive.write(entry, from: archive, to: file, limit: 128*1024*1024)
            return file
        }
        let strings = try index["xl/sharedStrings.xml"].map { try SharedStringsReader.read(extract($0)) } ?? []
        var result: [String:[ContractArchive.Row]] = [:]
        for (path,title) in try WorkbookSheetNames.ordered(archive:archive,index:index,directory:dir) {
            var number=ArabicText.latinDigits(title.trimmingCharacters(in:.whitespacesAndNewlines))
            for prefix in ["ورقة","sheet"] where number.lowercased().hasPrefix(prefix) {
                number=String(number.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces)
                break
            }
            guard number.allSatisfy({ $0.isNumber }), let n=Int(number), (1...12).contains(n), let sheet=index[path] else {
                throw invalid("يجب تسمية أوراق السنة بالأرقام من 1 إلى 12. الورقة: "+title)
            }
            guard expectedMonths.contains(n) else { throw invalid(requirement) }
            let month=DeductionCalendar.months[n-1]+" "+String(year)
            guard result[month]==nil else { throw invalid("شهر مكرر: "+title) }
            var rows: [ContractArchive.Row]=[]
            var columns: [Int]?
            var failure: Error?
            var line=0
            try WorksheetReader.read(extract(sheet),sharedStrings:strings,onRowNumber:{ line=$0 }) { values in
                guard failure==nil else { return }
                if let columns {
                    let cells=columns.map { values.indices.contains($0) ? values[$0].trimmingCharacters(in:.whitespacesAndNewlines) : "" }
                    if ["المجموع","المجموع الكلي","الإجمالي","المجموع العام"].map(ArabicText.normalize).contains(ArabicText.normalize(cells[0])) { return }
                    if cells[1].isEmpty && cells[2].isEmpty { return }
                    func money(_ value: String) -> Decimal? {
                        let digits=ArabicText.latinDigits(value)
                        guard digits.range(of:#"^(?:[0-9]+|[0-9]{1,3}(?:[,٬][0-9]{3})+)(?:[.٫][0-9]+)?(?:[Ee][+-]?[0-9]+)?$"#,options:.regularExpression) != nil else { return nil }
                        let normalized=ArabicText.latinDigits(value).replacingOccurrences(of:",",with:"").replacingOccurrences(of:"٬",with:"").replacingOccurrences(of:"٫",with:".").filter { !$0.isWhitespace }
                        return Decimal(string:normalized,locale:Locale(identifier:"en_US_POSIX"))
                    }
                    let nominal=money(cells[1]),withheld=money(cells[2])
                    guard !cells[0].isEmpty,
                          cells[1].isEmpty || nominal.map(ContractSettlement.sourceAmount)==true,
                          cells[2].isEmpty || withheld.map(ContractSettlement.sourceAmount)==true else {
                        failure=invalid("راجع الاسم والاسمي والتوقيفات في الورقة "+title+"، الصف "+String(line));return
                    }
                    if (nominal ?? 0)==0 && (withheld ?? 0)==0 { return }
                    rows.append(.init(name:cells[0],rank:cells[3].isEmpty ? "عقود" : cells[3],workplace:cells[4],nominal:nominal,withheld:withheld))
                } else {
                    let heads=values.map { ArabicText.normalize($0.trimmingCharacters(in:.whitespacesAndNewlines)) }
                    func find(_ aliases: [String]) -> Int { heads.firstIndex(where:Set(aliases.map(ArabicText.normalize)).contains) ?? -1 }
                    let name=find(["الاسم","الاسم الكامل","اسم المنتسب","اسم الموظف","اسم العقد","الاسم الرباعي","الاسم الثلاثي"])
                    guard name>=0 else { return }
                    let nominal=find(["الاسمي","الراتب الاسمي"]), withheld=find(["تقاعد 5 %","تقاعد 5%","تقاعد 5 ٪","تقاعد 5٪","توقيفات تقاعدية","التوقيفات التقاعدية","التوقيفات الفعلية","التوقيفات"])
                    guard nominal>=0,withheld>=0 else { failure=invalid("راجع عمودي الاسمي والتوقيفات في الورقة "+title);return }
                    columns=[name,nominal,withheld,find(["الرتبة","الرتبة والعنوان الوظيفي","العنوان الوظيفي"]),find(["محل العمل","مكان العمل","الوحدة","الفوج او المديرية"])]
                }
            }
            if let failure { throw failure }
            guard columns != nil else { throw invalid("لم توجد عناوين الرواتب في الورقة "+title) }
            result[month]=rows
        }
        guard result.count==expectedMonths.count,result.values.contains(where:{ !$0.isEmpty }) else {
            throw invalid(requirement)
        }
        return result
    }
}
