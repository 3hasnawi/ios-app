// swiftc SalaryApp/ClipboardAmount.swift SalaryApp/HomePinnedReports.swift Checks/PhoneReportTests.swift -o /tmp/phone-reports
@main
struct PhoneReportTests {
    static func main() {
        precondition(ClipboardAmount.text(177699996) == "177699996")
        precondition(ClipboardAmount.text(0.07) == "0.07")
        precondition(ClipboardAmount.text(-125.91) == "-125.91")
        precondition(ClipboardAmount.text(0) == "0")
        precondition(ClipboardAmount.text(.infinity) == nil)
        let pins = WorkReport.allCases
        var cases = 0
        for a in pins {
            for b in pins {
                let moved = WorkReport.moving(a, to: b, in: pins)
                precondition(moved.firstIndex(of: a) == pins.firstIndex(of: b))
                precondition(moved.filter { $0 != a } == pins.filter { $0 != a })
                let saved = WorkReport.saving(moved, previous: "bankCSV|futureItem|leavePayments")
                precondition(saved.contains("futureItem"))
                precondition(WorkReport.pins(saved: saved, legacyHidden: "") == moved)
                cases += 1
            }
        }
        precondition(WorkReport.moving(.food, to: .fund, in: [.fund]) == [.fund])
        let months = ["A","B","C"]
        let saved = ["A","A","C","B"]
        precondition(ReportFilterMemory.audit(saved, months: months, anchor: "A")?.0 == "C")
        precondition(ReportFilterMemory.audit(saved, months: months, anchor: "B") == nil)
        precondition(ReportFilterMemory.audit(saved, months: ["D"] + months, anchor: "A") == nil)
        precondition(ReportFilterMemory.audit(saved, months: ["A","B"], anchor: "A") == nil)
        precondition(ReportFilterMemory.audit([], months: [], anchor: "") == nil)
        precondition(ReportFilterMemory.audit(["A","A","B","B"], months: months, anchor: "A") == nil)
        precondition(ReportFilterMemory.validPeriod(202612, 202701, in: [202612,202701]))
        precondition(!ReportFilterMemory.validPeriod(202701, 202612, in: [202612,202701]))
        precondition(!ReportFilterMemory.validPeriod(202612, 202701, in: [202612]))
        print("OK: \(cases) moves, pin persistence, audit and period validation")
    }
}
