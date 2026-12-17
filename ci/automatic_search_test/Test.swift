import Foundation
import SwiftData

@main struct Test {
    static let first = "منتسب ألف وهمي"
    static let second = "منتسب باء وهمي"
    static let trustOnly = "أمانة اختبارية فقط"
    static func entry(_ name: String, month: Int, amount: Int64, status: String = "", note: String = "") -> SalaryTrust.Entry {
        SalaryTrust.Entry(id: UUID().uuidString, name: name, rank: "موظف", workplace: "قسم اختباري", year: 2026, month: month,
            amount: amount, caseStatus: "", note: note, importedStatus: status, legacyPaid: status == "صرف",
            reviewPending: status == "مراجعة", payments: [])
    }
    @MainActor static func main() async throws {
        let a = SavedExecutionAccount(entity: "أمانة اختبار", iban: "IQ01", branch: "", swift: "")
        let b = SavedExecutionAccount(entity: "امانة اختبار", iban: "iq01", branch: "فرع تجريبي", swift: "")
        let archiveData = try JSONEncoder().encode([a,b])
        let reconciled = try ExecutionAccountStore.decode(archiveData)
        precondition(reconciled.count == 1 && reconciled[0].branch == b.branch && reconciled[0].iban == a.iban)
        let conflict = SavedExecutionAccount(entity: b.entity, iban: "IQ02", branch: "", swift: "")
        let conflictData = try JSONEncoder().encode([a,conflict])
        do { _ = try ExecutionAccountStore.decode(conflictData); fatalError("conflicting account accepted") }
        catch { precondition(error.localizedDescription.contains("IQ01") && error.localizedDescription.contains("IQ02")) }
        do { _ = try ExecutionAccountStore.encode([a,conflict]); fatalError("conflicting restore accepted") }
        catch { precondition(error.localizedDescription.contains("IBAN")) }

        ExecutionAccountStore.saveEncoded(archiveData)
        let firstImport = ImportedExecutionAccount(entity: a.entity, iban: "IQ01", branch: "", swift: "TEST")
        let otherImport = ImportedExecutionAccount(entity: b.entity, iban: "IQ02", branch: "", swift: "")
        do { _ = try ExecutionAccountStore.merge([firstImport, otherImport]); fatalError("conflicting import accepted") }
        catch { precondition(UserDefaults.standard.data(forKey: ExecutionAccountStore.storageKey) == archiveData) }
        let counts = try ExecutionAccountStore.merge([firstImport])
        let merged = try ExecutionAccountStore.load()
        precondition(counts.updated == 1 && counts.added == 0 && merged.count == 1 && merged[0].branch == b.branch && merged[0].swift == "TEST")
        UserDefaults.standard.removeObject(forKey: ExecutionAccountStore.storageKey)

        let fields = [AutomaticSearchQuery.Field(label: "name", value: "أَحمد التجريبي"), .init(label: "number", value: "001234"),
                      .init(label: "mother", value: "مريم اختبارية"), .init(label: "amount", value: "100000.0")]
        precondition(AutomaticSearchQuery("احمد ٠٠١٢٣٤").match(fields) != nil)
        precondition(AutomaticSearchQuery("١٢ ٣٤").match(fields) == "number")
        precondition(AutomaticSearchQuery("احمد رقم غير موجود").match(fields) == nil)
        precondition(AutomaticSearchQuery("1000000").match(fields) == nil)
        precondition(AutomaticSearchQuery("احمد 123").digits == nil)
        precondition(AutomaticSearchQuery(" ").match(fields) == nil)
        let base = [AutomaticSearchQuery.Field(label: "name", value: "اسم تجريبي")]
        var detailReads = 0
        func details() -> [AutomaticSearchQuery.Field] {
            detailReads += 1
            return [.init(label: "detail", value: "رصيد ١٢٣")]
        }
        precondition(AutomaticSearchQuery("تجريبي").match(base, additional: details) == "name" && detailReads == 0)
        precondition(AutomaticSearchQuery("اسم رصيد").match(base, additional: details) == "name" && detailReads == 1)
        precondition(AutomaticSearchQuery("123").match(base, additional: details) == "detail" && detailReads == 2)
        let schema = Schema([PayrollMonth.self, Employee.self, Deduction.self, StaffMember.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        SharedModel.container = container
        let context = ModelContext(container)
        let newer = "تشرين الثاني 2026", older = "تشرين الأول 2026"
        let monthA = PayrollMonth(name: newer, employeeCount: 2, deductionCount: 1)
        let monthB = PayrollMonth(name: older, employeeCount: 1, deductionCount: 2)
        context.insert(monthA); context.insert(monthB)
        context.insert(StaffMember(name: first, mother: "مريم اختبارية", statNumber: "001234", unifiedNumber: "987654",
            rank: "موظف", status: "مستمر", workplace: "قسم وهمي", sections: [.init(title: "اختبار", fields: [.init(label: "بيان إضافي", value: "كلمة مشتركة")])]))
        context.insert(StaffMember(name: second, mother: "فاطمة اختبارية", statNumber: "008888", unifiedNumber: "111222",
            rank: "موظف", status: "مستمر", workplace: "قسم وهمي", sections: []))
        context.insert(Employee(month: newer, name: first, rank: "موظف", workplace: "قسم وهمي", netSalary: 700))
        context.insert(Employee(month: older, name: first, rank: "موظف", workplace: "قسم وهمي", netSalary: 600))
        let raw = PayrollColumnSnapshot.encode(headers: ["حقل غير معروف"], values: ["معلومة نادرة 777"])
        context.insert(Employee(month: newer, name: second, rank: "موظف", workplace: "قسم وهمي", netSalary: 800,
            details: ["ملاحظة خاصة": "كلمة مشتركة", "بيان إضافي": "مريم اختبارية"], rawColumnsData: raw))
        context.insert(Deduction(month: newer, employeeName: first, title: "جهة وهمية مستقلة", amount: 71, note: "إضبارة ١٢٣/٢٠٢٦"))
        let pastName = "منتسب قديم اختباري"
        for title in ["جهة ألف قديمة","جهة باء قديمة"] {
            context.insert(Deduction(month: older, employeeName: pastName, title: title, amount: 50, note: ""))
        }
        // مطابقة لاحقة تتجاوز حجم الدفعات ولا تسقط عند وجود نتائج سريعة للشخص الأول.
        for i in 0..<270 {
            context.insert(StaffMember(name: "موظف تجربة \(i)", mother: "أم وهمية", statNumber: "5\(i)", unifiedNumber: "6\(i)",
                rank: "اختبار", status: "مستمر", workplace: "قسم", sections: i == 269 ? [.init(title: "فحص", fields: [.init(label: "حقل متأخر", value: "معلومة متأخرة وحيدة")])] : []))
        }
        try context.save()
        let foodContainer = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let foodContext = ModelContext(foodContainer)
        let foodItem = "شركة عراق الجوال"
        let foodMonth = "شهر اختبار عقد الإطعام"
        for i in 0..<38 {
            let period = i == 37 ? older : foodMonth
            let note = i == 0 ? "إجازة مرضية" : (i == 1 ? "  إجازة   مرضية  " : (i == 2 || i == 35 ? "تنسيب" : ""))
            let fallback = i == 3 || i == 4 ? "  تسوية   سابقة " : (i == 1 ? "قيمة احتياطية" : "")
            let raw = PayrollColumnSnapshot.encode(headers: ["اسم الاستقطاع", "اسم الاستقطاع ٢", "ملاحظات التسوية"],
                                                   values: ["غير معني", fallback, i == 3 ? "  " : note])
            var details: [String: String] = [:]
            if i == 1 || i == 4 { details = ["2اسم الاستقطاع": fallback] }
            if i == 2 { details = ["ملاحظات التسوية": note] }
            foodContext.insert(Employee(month: period, name: "منتسب عقد تجريبي", rank: "", workplace: "قسم \(i)",
                netSalary: 0, items: [foodItem: i == 35 ? 30000 : (i == 36 ? 0 : 6000)],
                details: details, rawColumnsData: i == 2 || i == 4 ? nil : raw))
        }
        try foodContext.save()
        let foodGroup = ReportGroup(kind: .payroll, month: foodMonth, title: foodItem, count: 0, total: 0, byEntity: false)
        let subscribers = try await ReportEngine(modelContainer: foodContainer).rows(for: foodGroup)
        let amounts = FoodContractReport.rows(from: subscribers)
        precondition(amounts.map(\.amount) == [6000, 30000] && amounts[0].count == 35 && amounts[0].total == 210000)
        precondition(amounts[0].notes == "إجازة مرضية، تسوية سابقة، تنسيب" && amounts[1].notes == "تنسيب")
        precondition(amounts[0].people.first { $0.workplace == "قسم 1" }?.note == "إجازة مرضية")

        for i in [3, 4] { precondition(amounts[0].people.first { $0.workplace == "قسم \(i)" }?.note == "تسوية سابقة") }
        precondition(amounts[0].people.first { $0.workplace == "قسم 5" }?.note == "")

        let field = FoodNoteEdits.field(amounts[0], month: foodMonth)
        var edits = try FoodNoteEdits.read(nil)
        let leaveKey = FoodNoteEdits.leaveField(month: foodMonth, item: foodItem)
        precondition(edits.leaveNote(month: foodMonth, item: foodItem) == FoodNoteEdits.defaultLeaveNote)
        let sizeKey = FoodNoteEdits.leaveSizeField(month: foodMonth, item: foodItem)
        precondition(edits.leaveSize(month: foodMonth, item: foodItem) == 10)
        for size in [8, 10, 18, 7, 19] {
            edits.values[sizeKey] = String(size)
            precondition(edits.leaveSize(month: foodMonth, item: foodItem) == ((8...18).contains(size) ? size : 10))
        }
        edits.values[sizeKey] = "18"
        edits.values[leaveKey] = "نص اختباري"
        edits.values[field] = ""
        let storedEdits = try FoodNoteEdits.read(JSONEncoder().encode(edits.values))
        precondition(storedEdits.leaveSize(month: foodMonth, item: foodItem) == 18)
        precondition(storedEdits.leaveSize(month: older, item: foodItem) == 10)
        precondition(storedEdits.leaveNote(month: foodMonth, item: foodItem) == "نص اختباري")
        precondition(storedEdits.leaveNote(month: older, item: foodItem) == FoodNoteEdits.defaultLeaveNote)
        precondition(storedEdits.leaveNote(month: foodMonth, item: "بند آخر") == FoodNoteEdits.defaultLeaveNote)
        edits.values[leaveKey] = ""
        precondition(edits.leaveNote(month: foodMonth, item: foodItem).isEmpty)
        edits.values[leaveKey] = nil
        precondition(edits.leaveNote(month: foodMonth, item: foodItem) == FoodNoteEdits.defaultLeaveNote)
        precondition(storedEdits.text(amounts[0], month: foodMonth).isEmpty)
        precondition(storedEdits.text(amounts[0], month: older) == amounts[0].notes)
        precondition(storedEdits.text(amounts[1], month: foodMonth) == amounts[1].notes)
        edits.values[field] = nil
        precondition(edits.text(amounts[0], month: foodMonth) == amounts[0].notes)
        precondition(field.hasSuffix("\u{1f}6000"))

        let ledger = SalaryTrust.Ledger(version: 2, entries: [
            entry(first, month: 8, amount: 300, note: "مرجع مشترك وهمي"),
            entry(first, month: 9, amount: 200, status: "صرف"),
            entry(first, month: 7, amount: 100, status: "مراجعة"),
            entry(trustOnly, month: 6, amount: 500, note: "مرجع مشترك وهمي")], openingImported: true)
        let trustData = try SalaryTrust.encode(ledger)
        let started = Date()
        func find(_ query: String, data: Data? = nil) async throws -> SmartSearchResults {
            try await SmartSearch.find(query, months: [monthA, monthB], accountData: Data(), trustData: data ?? trustData)
        }
        let name = try await find(first)
        precondition(name.people.count == 1 && name.people[0].hasPayroll && name.people[0].hasStaff && name.people[0].hasTrust)
        precondition(name.people[0].hit.month == newer && name.people[0].hit.netSalary == 700)
        let summary = name.people[0].hit.trust!
        precondition(summary.months == 3 && summary.total == 600 && summary.paid == 200 && summary.remaining == 300 && summary.review == 100 && !summary.allPaid)
        let past = try await find(pastName)
        precondition(past.people.count == 1 && past.people[0].hit.hasDeduction && !past.people[0].hasPayroll && past.groups.isEmpty)
        let mother = try await find("مريم اختبارية")
        precondition(Set(mother.people.map(\.name)) == Set([first, second]))
        precondition(mother.people.contains { $0.name == first && $0.hasTrust && $0.hasPayroll && $0.hit.matchLabel?.contains("الأم") == true })
        let stat = try await find("٠٠١ ٢٣٤")
        precondition(stat.people.contains { $0.name == first && $0.hasTrust })
        let unified = try await find("٩٨٧٦٥٤")
        precondition(unified.people.contains { $0.name == first })
        let mixed = try await find("ألف 001234")
        precondition(mixed.people.count == 1 && mixed.people[0].name == first)
        let invalidMixed = try await find("باء 001234")
        precondition(invalidMixed.people.isEmpty)
        let shared = try await find("كلمة مشتركة")
        precondition(Set(shared.people.map(\.name)).isSuperset(of: [first, second]))
        let rare = try await find("معلومة نادرة 777")
        precondition(rare.people.contains { $0.name == second && $0.hasPayroll })
        let late = try await find("معلومة متأخرة وحيدة")
        precondition(late.people.contains { $0.name == "موظف تجربة 269" })
        let orphan = try await find(trustOnly)
        precondition(orphan.people.count == 1 && orphan.people[0].hasTrust && !orphan.people[0].hasPayroll && !orphan.people[0].hasStaff)
        let byNote = try await find("مرجع مشترك وهمي")
        precondition(Set(byNote.people.map(\.name)) == Set([first, trustOnly]))
        precondition(byNote.people.first { $0.name == first }!.hasPayroll)
        let deduction = try await find("١٢٣/٢٠٢٦")
        precondition(deduction.groups.contains { $0.title == "جهة وهمية مستقلة" })
        let paidData = try SalaryTrust.encode(SalaryTrust.Ledger(version: 2, entries: [entry(first, month: 9, amount: 200, status: "صرف")], openingImported: true))
        let paid = try await find(first, data: paidData)
        precondition(paid.people[0].hit.trust!.allPaid && paid.people[0].hit.trust!.remaining == 0)
        let empty = try await find(first, data: Data())
        precondition(!empty.people[0].hasTrust)
        let damaged = try await find(first, data: Data("corrupt".utf8))
        precondition(damaged.trustError != nil && damaged.people.contains { $0.name == first } && !damaged.people[0].hasTrust)
        var partialSeen = false
        let complete = try await SmartSearch.find(first, months: [monthA, monthB], accountData: Data(), trustData: trustData) { partial in
            partialSeen = partialSeen || partial.people.contains { $0.name == first }
        }
        precondition(partialSeen && complete.people.count == 1)
        // Early cards must retain the final identity and the most recent salary.
        for (query, reference) in [(first, name), ("٠٠١ ٢٣٤", stat), ("٩٨٧٦٥٤", unified), ("مريم اختبارية", mother)] {
            var preview: UnifiedHit?
            let streamed = try await SmartSearch.find(query, months: [monthA, monthB], accountData: Data(), trustData: trustData) { partial in
                if preview == nil { preview = partial.people.first { $0.name == first }?.hit }
            }
            precondition(preview?.month == newer && preview?.netSalary == 700)
            precondition(streamed.people.map(\.hit) == reference.people.map(\.hit))
        }
        let cancellation = Task { try await find("معلومة متأخرة وحيدة") }; cancellation.cancel()
        do { _ = try await cancellation.value; fatalError("Search cancellation ignored") } catch is CancellationError { }
        let unchanged = try context.fetchCount(FetchDescriptor<Employee>())
        let trustedCount = try SalaryTrust.decode(trustData).entries.count
        precondition(unchanged == 3 && trustedCount == 4)
        print("Automatic search passed: names/mothers/IDs, mixed fields, deep results beside fast hits, unknown payroll columns, late batches, trust-only people, unique cards and latest salary, paid/review separation, replacement/corrupt ledgers, progressive results and cancellation; \(Date().timeIntervalSince(started)) seconds")
    }
}
