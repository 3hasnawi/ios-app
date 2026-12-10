import Foundation

nonisolated enum ContractStatistics {
    private struct Figures {
        let count:Int
        let paid:Decimal
        let withheld:Decimal?

        static func sum(_ rows:[Self]) -> Self {
            rows.reduce(Self(count:0,paid:0,withheld:0)) { a,b in
                Self(count:a.count+b.count,paid:a.paid+b.paid,withheld:a.withheld.flatMap { x in b.withheld.map { x+$0 } })
            }
        }
    }

    static func sheet(_ records:[(name:String,record:ContractSettlement)],year:Int?,header:String,
                      sources:[String:[ContractArchive.Row]]) throws -> ReportSheet {
        var figures=[Int:Figures]()
        for (name,record) in records {
            let period=MonthName.sortKey(name)
            guard record.approvedRows != nil,year==nil || period/100==year else { continue }
            guard (1...12).contains(period%100),figures[period]==nil,record.valid else { throw ContractSettlement.Failure.invalid }
            var withheld:Decimal?
            if year != nil {
                let source=sources.first { MonthName.sortKey($0.key)==period }?.value
                let people=try record.approvedPeople(payroll:source)
                if people.allSatisfy({ $0.reportedWithholding != nil }) { withheld=people.reduce(Decimal.zero) { $0+($1.reportedWithholding ?? 0) } }
            }
            figures[period]=Figures(count:record.count,paid:record.actual,withheld:withheld)
        }
        guard !figures.isEmpty else { throw ContractSettlement.Failure.invalid }
        let years=Set(figures.keys.map { $0/100 }).sorted()
        var labels=["الشهر"],widths=[20.0]
        if year != nil {
            labels += ["عدد العقود","حصة ١٢٪","المسدّد ٥٪","المسدّد ١٧٪"]
            widths += [15,24,26,25]
        } else {
            for y in years { labels += ["\(y) · العدد","\(y) · المسدّد ١٧٪"];widths += [14,23] }
        }
        func format(_ n:Decimal) -> String { n.formatted(.number.precision(.fractionLength(0...38)).locale(AppSettings.locale)) }
        var rows=[[String]](),numeric=[Int:[Double?]]()
        for month in 1...13 {
            let totals=month==13
            var row=[totals ? "مجموع الاشتراكات الشهرية" : DeductionCalendar.months[month-1]]
            for y in years {
                let v=totals ? Figures.sum(figures.filter { $0.key/100==y }.map(\.value)) : figures[y*100+month]
                var values:[Decimal?]=[v.map { Decimal($0.count) }]
                if year != nil { values += [v.flatMap { r in r.withheld.map { r.paid-$0 } },v?.withheld] }
                values.append(v?.paid)
                for amount in values {
                    numeric[row.count,default:[]].append(amount.map { NSDecimalNumber(decimal:$0).doubleValue })
                    row.append(amount.map(format) ?? "—")
                }
            }
            rows.append(row)
        }
        let period=year.map { String($0) } ?? ("مقارنة السنوات · مجموع المسدّد "+format(figures.values.reduce(Decimal.zero) { $0+$1.paid }))
        return ReportSheet(header:header,title:"إحصائية تسديد ضمان العقود · "+period,
            columns:labels.indices.map { .init(title:labels[$0],width:widths[$0],kind:.text) },
            rows:rows,amounts:Array(repeating:0,count:rows.count),showTotal:false,auditLayout:true,deductionList:true,
            highlightLastRow:true,workbookNumbers:numeric,contractStatistics:true,comparisonYears:year==nil ? years : [])
    }
}
