import Foundation
import SwiftData

@MainActor func testCaseReferences(container: ModelContainer) async throws {
    let importer = DataImporter(modelContainer: container)
    let person = DeductionPerson(key: ArabicText.matchKey("منتسب تجريبي"), name: "منتسب تجريبي", detail: "")
    let entity = "جهة تجريبية"
    func row(_ ref: String, _ amount: Double?, name: String = "منتسب تجريبي", title: String = "جهة تجريبية") -> ImportedDeduction {
        .init(employeeName: name, title: title, amount: amount, note: ref)
    }
    try await importer.replaceDeductions(month: "أيلول 2026", with: [
        row("١٢ / ٢٠٢٥", 40), row("12/2025", 10), row("12/2026", 60), row("", 7),
        row("99", 1000, name: "منتسب آخر"), row("88", 900, title: "جهة أخرى")
    ])
    try await importer.replaceDeductions(month: "تشرين الأول 2026", with: [
        row(DeductionStatus.encode("موقوف", note: "12/2025"), nil), row(DeductionStatus.encode("هارب", note: ""), nil)
    ])
    let engine = EmployeeDeductionEngine(modelContainer: container)
    let options = try await engine.availableMonths(person: person, entity: entity)
    precondition(Set(options.references.map(\.id)) == ["12/2025", "12/2026"])
    let selected = options.references.first { $0.id == "12/2025" }!
    precondition(options.byReference[selected.id]?.keys == [202609, 202610])
    precondition(options.byReference["12/2026"]?.keys == [202609])
    let filtered = try await engine.statement(person: person, entity: entity, from: 202609, to: 202610, reference: selected)
    precondition(filtered.total == 50 && filtered.references == [selected.title])
    if case .status(nil, ["موقوف"]) = filtered.rows[1].state {} else { fatalError("Wrong case status") }
    let all = try await engine.statement(person: person, entity: entity, from: 202609, to: 202610)
    precondition(all.total == 117)
    try await importer.replaceDeductions(month: "تشرين الثاني 2026", with: [row("", 9, title: "جهة بلا إضبارة")])
    let noCases = try await engine.availableMonths(person: person, entity: "جهة بلا إضبارة")
    precondition(noCases.references.isEmpty && noCases.all.keys == [202611])
    print("Employee case selection, dates, repeated references, statuses and combined totals passed")
    let exact = try await engine.statement(person: person, entity: entity, from: 202609, to: 202610, reference: selected, amount: 40)
    precondition(exact.total == 40 && options.byAmount[selected.id]?[40]?.keys == [202609])
    let bank = "مصرف تجريبي"
    try await importer.replaceDeductions(month: "أيلول 2026", with: [
        row("", 25000, title: bank), row("", 50000, title: bank), row("", 25000, title: "آخر")
    ])
    try await importer.replaceDeductions(month: "تشرين الأول 2026", with: [row("", 25000, title: bank)])
    let choices = try await engine.availableMonths(person: person, entity: bank)
    precondition(choices.references.isEmpty && choices.byAmount[nil]?[25000]?.keys == [202609,202610])
    precondition(choices.byAmount[nil]?[50000]?.keys == [202609])
    for (value, sum) in [(nil as Double?,100000.0),(25000,50000),(50000,50000)] {
        let report = try await engine.statement(person: person, entity: bank, from: 202609, to: 202610, amount: value)
        precondition(report.total == sum && report.selectedAmount == value)
    }
    try await importer.replaceDeductions(month: "أيلول 2026", with: [
        row("12/2025", 10.25), row("12/2025", 10.25), row("12/2025", 10.26), row("13/2025", 10.25)
    ])
    let repeated = try await engine.statement(person: person, entity: entity, from: 202609, to: 202609, reference: selected, amount: 10.25)
    precondition(repeated.total == 20.5 && repeated.amountLabel?.contains("10.25") == true)
    print("PASS employee amount, case, repeated decimals, no case, month choices")
}
