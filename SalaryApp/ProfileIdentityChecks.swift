#if DEBUG
import SwiftData
import Foundation

@MainActor enum ProfileIdentityChecks {
    static func run() async throws -> String {
        let schema = Schema([PayrollMonth.self, Employee.self, Deduction.self, StaffMember.self, ExecutionAccount.self])
        let db = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let ctx = db.mainContext
        let name = "منتسب اختبار التعارض"
        let m = ["كانون الثاني 2026","شباط 2026","آذار 2026","نيسان 2026"]
        let ids = ["١٢٣","123","456","456"]
        for i in m.indices {
            ctx.insert(PayrollMonth(name:m[i],employeeCount:i == 3 ? 2 : 1,deductionCount:1))
            ctx.insert(Employee(month:m[i],name:name,rank:"",workplace:"",netSalary:1000,details:["الرقم الموحد":ids[i]]))
            ctx.insert(Deduction(month:m[i],employeeName:name,title:"اختبار",amount:50,note:""))
        }
        ctx.insert(Employee(month:m[3],name:name,rank:"",workplace:"",netSalary:2000))
        try ctx.save()
        let rows = try ctx.fetch(FetchDescriptor<Employee>())
        let check = ProfileIdentity(pay: rows.map { ($0.month,$0.details["الرقم الموحد"] ?? "") })
        struct Failure: Error {}
        let dec = "كانون الأول 2026"
        let jan = "كانون الثاني 2027"
        let valid = ProfileIdentity(pay: [(m[0],"456"),(dec,"١٢٣"),(jan,"123")])
        let changed = ProfileIdentity(pay: [(dec,"123"),(jan,"456")])
        guard check.duplicates == [m[3]], check.number == nil,
              valid.number == "123", valid.numberMonth == jan, valid.notes.isEmpty,
              changed.number == nil, !changed.notes.isEmpty else { throw Failure() }
        let engine = EmployeeDeductionEngine(modelContainer: db)
        let person = DeductionPerson(key:ArabicText.matchKey(name),name:name,detail:"")
        for (first,last) in [(4,4)] {
            do {
                _ = try await engine.statement(person:person,entity:"اختبار",from:202600+first,to:202600+last)
                throw Failure()
            } catch EmployeeDeductionError.identityConflict { }
        }
        let safe = try await engine.statement(person:person,entity:"اختبار",from:202601,to:202603)
        guard safe.total == 150 else { throw Failure() }
        func add(_ month: String, _ label: String, _ number: String, _ amount: Double) {
            ctx.insert(Employee(month: month, name: label, rank: "", workplace: "", netSalary: amount,
                                details: ["الرقم الوظيفي":"999", "الرقم الموحد":number]))
        }
        add(dec, "متكرر", "101", 100)
        add(dec, "متكرر", "102", 200)
        add(jan, "متكرر", "١٠٢", 200)
        add(jan, "متكرر", "101", 150)
        add(jan, "أول", "٣٤٥", 70)
        add(jan, "ثان", "345", 60)
        add(dec, "بدون", "", 15)
        add(dec, "بدون", "", 35)
        add(jan, "بدون", "", 18)
        add(jan, "بدون", "0", 37)
        try ctx.save()
        let result = try await ReportEngine(modelContainer: db).salaryAudit(from: dec, to: jan)
        guard let shared = result.checks.first(where: { $0.id == "ids" })?.rows,
              shared.count == 1, shared.first?.shared?.number == "345",
              Set(shared.first?.shared?.names ?? []) == ["أول", "ثان"],
              result.rows(.net).count == 1, result.rows(.net).first?.difference == 50 else { throw Failure() }
        return "PASS months=4 duplicate=isolated nameMatch=ok safeTotal=150"
    }
}
#endif
