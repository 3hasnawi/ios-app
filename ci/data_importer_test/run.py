from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[2]
models=(root/'SalaryApp/Models.swift').read_text()
source=(root/'SalaryApp/ExcelImporter.swift').read_text()
records=source[:source.index('/// تحفظ الحالة')].replace('import ZIPFoundation','')
arabic=(root/'SalaryApp/ArabicText.swift').read_text().split('\nenum Money')[0]
statement=(root/'SalaryApp/EmployeeDeductions.swift').read_text()
engine='import Foundation\nimport SwiftData\n'+statement[statement.index('nonisolated struct DeductionPerson'):statement.index('struct EmployeeDeductionsView:')]
engine += source[source.index('nonisolated enum DeductionStatus'):source.index('nonisolated enum AnnualDeductionAmount')]
engine += '\nenum Num { static func digits(_ text: String) -> String { text } }\n'
main='''import Foundation
import SwiftData
func tr(_ a:String,_ b:String)->String { a }
typealias ProgressSink = @Sendable (Double)->Void
struct ImportResult: Sendable { var employees:[ImportedEmployee]=[]; var deductions:[ImportedDeduction]=[] }
@main struct Test {
 @MainActor static func main() async throws {
  let schema=Schema([PayrollMonth.self,Employee.self,Deduction.self])
  let container=try ModelContainer(for:schema,configurations:[ModelConfiguration(isStoredInMemoryOnly:true)])
  let importer=DataImporter(modelContainer:container)
  let sep="أيلول 2026", oct="تشرين الأول 2026"
  let original=ImportedEmployee(name:"وهمي أصلي",rank:"موظف",workplace:"اختبار",netSalary:1000)
  let replacement=ImportedEmployee(name:"وهمي معدل",rank:"موظف",workplace:"اختبار",netSalary:1500)
  let deduction=ImportedDeduction(employeeName:replacement.name,title:"جهة وهمية",amount:100,note:"")
  try await importer.replacePayroll(month:sep,with:[original])
  try await importer.replaceDeductions(month:sep,with:[deduction])
  try await importer.replacePayroll(month:oct,with:[original])
  // ملف رواتب مستقل لنفس الشهر لا يمحو استقطاعاته.
  try await importer.replacePayroll(month:sep,with:[replacement])
  var verify=ModelContext(container)
  let firstDeductions = try verify.fetchCount(FetchDescriptor<Deduction>())
  precondition(firstDeductions == 1)
  // ملف استقطاعات مستقل لا يمحو الرواتب.
  try await importer.replaceDeductions(month:sep,with:[deduction,deduction])
  verify=ModelContext(container)
  let employees=try verify.fetch(FetchDescriptor<Employee>())
  precondition(employees.count == 2 && employees.contains { $0.month==sep && $0.name==replacement.name })
  let backfill = ["تشرين الثاني 2025", "كانون الأول 2025", "كانون الثاني 2026", "شباط 2026",
                  "آذار 2026", "نيسان 2026", "أيار 2026", "حزيران 2026", "تموز 2026", "آب 2026"]
  for month in backfill { try await importer.replacePayroll(month:month,with:[original]) }
  do { try await importer.replacePayroll(month:"تشرين الأول 2025",with:[original]); fatalError("Accepted payroll older than the twelve retained months") }
  catch PayrollReplacementError.olderMonth { }
  verify=ModelContext(container)
  let retainedEmployees = try verify.fetch(FetchDescriptor<Employee>())
  precondition(retainedEmployees.count == 12 && Set(retainedEmployees.map { $0.month }) == Set(backfill + [sep, oct]))
  let retainedDeductions = try verify.fetchCount(FetchDescriptor<Deduction>())
  precondition(retainedDeductions == 2)
  try await testCaseReferences(container: container)
  print("Split payroll/deduction import preserves the other dataset; old payroll rejected without mutation")
 }
}
'''
with tempfile.TemporaryDirectory() as temp:
 p=Path(temp)
 for file,text in [('Models.swift',models),('Records.swift',records),('Arabic.swift',arabic),('Engine.swift',engine),('Test.swift',main)]: (p/file).write_text(text)
 subprocess.run(['swiftc','Models.swift','Records.swift','Arabic.swift','Engine.swift',str(root/'SalaryApp/ProfileIdentity.swift'),str(root/'ci/data_importer_test/CaseReferenceTests.swift'),'Test.swift','-o','test'],cwd=p,check=True)
 subprocess.run([str(p/'test')],cwd=p,check=True)
