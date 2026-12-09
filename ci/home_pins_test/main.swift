precondition(WorkReport.pins(saved: nil, legacyHidden: "") == WorkReport.statements + [.archive])
precondition(WorkReport.pins(saved: nil, legacyHidden: "food|health") == [.entities, .mobileTax, .fund, .commandDeductions, .transferGroupAgencies, .leavePayments, .bankCSV, .accountZero, .contractGuarantee, .archive])
precondition(WorkReport.pins(saved: nil, legacyHidden: "entities|food|fund|health") == [.mobileTax, .commandDeductions, .transferGroupAgencies, .leavePayments, .bankCSV, .accountZero, .contractGuarantee, .archive])
precondition(WorkReport.pins(saved: "", legacyHidden: "") == [])
precondition(WorkReport.pins(saved: "salaryAudit|unknown|transferFiles|salaryAudit", legacyHidden: "")
             == [.salaryAudit, .transferFiles])
let expanded: [WorkReport] = [.salaryTrust, .fundingExpenses, .expenseVariance, .employeeDeductions, .payrollItems, .refunds, .archive]
precondition(WorkReport.sections == [.reports, .transferFiles, .deductionAudit, .salaryAudit] + expanded)
let selected = [.fund, .salaryAudit, .commandDeductions] + expanded
precondition(WorkReport.pins(saved: selected.map(\.rawValue).joined(separator: "|"), legacyHidden: "") == selected)
precondition(Set(WorkReport.sections + WorkReport.statements) == Set(WorkReport.allCases))

precondition(WorkReport.saving([.health], previous: "salaryTrust|bankStatement") == "health|bankStatement")
precondition(WorkReport.saving([], previous: "salaryTrust") == "")
precondition(WorkReport.saving([.salaryAudit, .health], previous: "food|bankStatement|salaryTrust") == "salaryAudit|bankStatement|health")

precondition(WorkReport.pins(saved: "transferGroupAgencies", legacyHidden: "") == [.transferGroupAgencies])
