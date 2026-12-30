import Foundation
import SwiftData
import ZIPFoundation
import CoreGraphics

@main struct BackupTests {
    static let months = ["تشرين الأول 2026", "تشرين الثاني 2026"]
    static let count = 3200

    struct Snapshot: Equatable {
        var payroll: [String: [Data?]] = [:]
        var net: [String: Double] = [:]
        var deductions: [String: Double] = [:]
        var staff: [String: Data] = [:]
        var summaries: [String: Data] = [:]

        init(_ container: ModelContainer) throws {
            let context = ModelContext(container)
            for employee in try context.fetch(FetchDescriptor<Employee>()) {
                let key = employee.month + employee.name
                precondition(payroll[key] == nil)
                payroll[key] = [Data(employee.rank.utf8), Data(employee.workplace.utf8), employee.rawColumnsData,
                                employee.itemsData, employee.detailsData, try JSONEncoder().encode(employee.netSalary)]
                net[employee.month, default: 0] += employee.netSalary ?? 0
            }
            for row in try context.fetch(FetchDescriptor<Deduction>()) {
                deductions[row.month + row.title, default: 0] += row.amount ?? 0
            }
            for row in try context.fetch(FetchDescriptor<StaffMember>()) { staff[row.name] = row.detailsData }
            for row in try context.fetch(FetchDescriptor<PayrollMonth>()) { summaries[row.name] = row.itemSummaryData }
        }
    }

    static func rejected(_ operation: () async throws -> Void) async {
        do { try await operation(); fatalError("Expected verification to stop") } catch {}
    }

    static func verifyLedgerFiles(_ defaults: UserDefaults, domain: String) throws {
        let key = BackupFormat.approvalKey
        let original = Data(repeating: 42, count: 6_000_000)
        let legacy = Data("[]".utf8)
        defaults.set(legacy, forKey: key)
        let old = defaults.persistentDomain(forName: domain)!
        defer { defaults.removeObject(forKey: key) }
        precondition(defaults.ledgerData(forKey: key) == legacy)
        let bytes = try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
        try BackupFormat.installSettings([key: bytes], in: defaults, domain: domain)
        let reopened = UserDefaults(suiteName: domain)!
        let reference = reopened.data(forKey: key)!
        precondition(reference.count < 100 && reopened.ledgerData(forKey: key) == original)
        let exported = try BackupFormat.captureSettings(from: reopened)
        precondition(exported[key] == bytes)
        var damaged = reference
        damaged[damaged.endIndex - 1] ^= 1
        defaults.set(damaged, forKey: key)
        do {
            _ = try BackupFormat.captureSettings(from: defaults)
            preconditionFailure("Missing ledger file accepted")
        } catch {}
        defaults.setPersistentDomain(old, forName: domain)
        precondition(defaults.ledgerData(forKey: key) == legacy)
        print("PASS external ledger restore, reopen, portable export, missing file and rollback")
    }

    @MainActor static func main() async throws {
        try await ImportFixture.check()
        do {
            func record(_ period: Int) -> MonthlyTransferApproval {
                .init(id: UUID(), period: period, month: String(period), approvedAt: 10, required: 600, rows: [], warnings: [], payer: "", payerAccount: "", entries: [], tax: nil, files: [.init(title: "test", ext: "pdf", data: Data([1]))])
            }
            var history = [record(202611),record(202612)]
            precondition(MonthlyTransferApproval.cancelForImport(&history, period: 202612) == "202612")
            let saved = try MonthlyTransferApproval.read(JSONEncoder().encode(history))
            precondition(saved[0].cancelledAt == nil && saved[0].files.count == 1 && saved[1].cancelledAt != nil && saved[1].files.isEmpty)
            let a = SavedExecutionAccount(entity: "صندوق شهداء الشرطة", iban: "IQ06TEST123000000000001", branch: "مصرف الرشيد فرع تجريبي", swift: "TESTIQBAAAA")
            do {
                let old = SavedExecutionAccount(entity: a.entity, iban: "IQ76TEST123000000000002", branch:"مصرف الرافدين فرع الأنبار",swift:a.swift)
                let links = ["fundFood","fundDonations","deduction|تسليف"]
                let templates: [[String:Any]] = links.map { ["title":$0,"transferLink":["entity":old.entity,"branch":old.branch,"entryId":$0],"recipient":old.branch,"account":old.iban] }
                let source: [String:Data] = [
                    "customTransferTemplatesV1":try JSONSerialization.data(withJSONObject:["version":1,"templates":templates]),
                    "transferLetterEntityLinks":try JSONSerialization.data(withJSONObject:["water":["title":"جهة","iban":old.iban,"accountKey":old.key]]),
                    MonthlyTransferApproval.key:try JSONEncoder().encode(history)
                ]
                let migration = try DirectoryMigration(before:[old],after:[a]) { source[$0] ?? Data() }
                let result = try JSONSerialization.jsonObject(with:migration.changes["customTransferTemplatesV1"]!) as! [String:Any]
                let updated = result["templates"] as! [[String:Any]]
                precondition(updated.count == 3 && migration.changes[MonthlyTransferApproval.key] == nil)
                for (i,t) in updated.enumerated() {
                    let link = t["transferLink"] as! [String:Any]
                    precondition(link["entryId"] as? String == links[i] && link["individualOnly"] as? Bool == true)
                    precondition(t["account"] as? String == a.iban && t["recipient"] as? String == a.branch)
                }
                let built = try JSONSerialization.jsonObject(with:migration.changes["transferLetterEntityLinks"]!) as! [String:[String:String]]
                precondition(built["water"]?["iban"] == a.iban)
                print("PASS IBAN migration, three distinct sources, individual links and unchanged approvals")
            }
            let month = "كانون الأول 2026"
            func item(_ title: String, _ value: Double, _ key: String?) -> TransferEntity {
                .init(group: ReportGroup(kind: .deductions, month: month, title: title, count: 1, total: value, byEntity: false), account: a, category: .otherBanks, missingAmounts: 0, beneficiaryName: a.entity, payrollRecipient: key)
            }
            let rows = [item("صندوق شهداء الشرطة (عقد إطعام)",300,"fundFood"),item("صندوق شهداء الشرطة (تبرعات)",200,"fundDonations"),item("صندوق شهداء الشرطة تسليف",100,nil)]
            do {
                typealias Links = TransferLetterEntityLinks
                let entry = TransferEntity(group: rows[2].group, account: a, category: .anbar, missingAmounts: 0)
                let x = UUID().uuidString.lowercased(), y = UUID().uuidString.lowercased()
                let options = [Links.Choice(id: x, title: "قالب"), .init(id: y, title: "قالب"), .init(id: "water", title: "موارد")]
                let templates: [[String:Any]] = [x,y].map { ["id": $0, "title":"قالب", "transferLink":["entity":a.entity]] }
                let original = try JSONSerialization.data(withJSONObject:["version":1, "templates":templates, "beneficiaryDefaults":["keep":1]])
                let saved = try JSONEncoder().encode(["housing":Links.Link(rows[0])])
                for id in [x,y,"water"] {
                    let output = try Links.selecting(id, for:entry, options: options, saved:saved, library:original)
                    let result = try Links.decode(output.links)
                    precondition(result["housing"] == Links.Link(rows[0]) && (result["water"]?.inactive == true) == (id != "water"))
                    let json = try JSONSerialization.jsonObject(with:output.library) as! [String:Any]
                    precondition((json["beneficiaryDefaults"] as! [String:Int])["keep"] == 1)
                    let kept = json["templates"] as! [[String:Any]]
                    precondition(kept.count == 2)
                    for t in kept {
                        let binding = t["transferLink"] as! [String:Any]
                        precondition((binding["inactive"] as? Bool == true) == ((t["id"] as! String) != id))
                        precondition(binding["entryId"] as? String == "deduction|" + entry.group.title)
                    }
                }
                let grouped = [Links.Choice(id: "otherBanks", title: "مجموعة")] + Array(options.prefix(2))
                let group = try Links.selecting("otherBanks", for:rows[2], options:grouped, saved:saved, library:original)
                let groupLinks = try Links.decode(group.links)
                precondition(groupLinks.count == 1)
                let bad = try? Links.selecting(x, for:rows[2], options:grouped, saved:saved, library:original)
                precondition(bad == nil)
                print("PASS exclusive source selection, same-title UUIDs, retained templates, group ownership")
            }
            precondition(rows.map(\.letterTitle) == ["صندوق شهداء الشرطة ( عقد الاطعام )","صندوق شهداء الشرطة ( تبرعات )","صندوق شهداء الشرطة ( تسليف )"])
            let csv = try TransferRules.csv(rows, category: .otherBanks, month: month, payer: "تجريبي", payerIBAN: "IQ76TEST123000000000002")
            precondition(!csv.isEmpty)
            do {
                try TransferRules.validateAccounts(rows + [item("جهة مختلفة",1,nil)])
                fatalError("accepted two beneficiaries")
            } catch { precondition(error.localizedDescription.contains("جهة مختلفة")) }
            let pending = TransferEntity(group: .init(kind: .deductions, month: month, title: "معلقة", count: 1, total: 50, byEntity: false), account: nil, category: .unresolved, missingAmounts: 0)
            precondition(!TransferRules.payerReady("  ", "IQ76TEST123000000000002"))
            precondition(!TransferRules.payerReady("دافع", ""))
            precondition(TransferRules.payerReady("دافع", "IQ76TEST123000000000002"))
            let ready = TransferRules.exportGroup(rows + [pending], category: .otherBanks, month: month)!
            let partial = try TransferRules.csv(ready, category: .otherBanks, month: month, payer: "تجريبي", payerIBAN: "IQ76TEST123000000000002")
            try TransferGroupCSVCheck.validate(partial, entities: rows, category: .otherBanks, month: month, payer: "تجريبي", payerIBAN: "IQ76TEST123000000000002")
            precondition(ready.count == 3 && !String(decoding: partial, as: UTF8.self).contains("معلقة"))
            let invalid = TransferEntity(group: pending.group, account: nil, category: .otherBanks, missingAmounts: 0)
            precondition(TransferRules.exportGroup(rows + [invalid], category: .otherBanks, month: month) == nil)
            let conflicting = TransferEntity(group: pending.group, account: a, category: .unresolved, missingAmounts: 0)
            precondition(TransferRules.exportGroup(rows + [conflicting], category: .otherBanks, month: month) == nil)
            let lines: [TransferBookCoverage.Line] = [
                .init(id:"a",title:"١",expected:50,current:50,books:["أ"],category:"rafidain"),
                .init(id:"b",title:"٢",expected:30,current:30,books:["ب"],category:"otherBanks"),
                .init(id:"c",title:"٣",expected:15,current:15,books:["ج"]),
                .init(id:"d",title:"٤",expected:5,notes:["حساب غير مربوط"])]
            let check = TransferBookCoverage(required: 100, rows: lines, warnings: [])
            let totals = TransferBookCoverage.distribution(lines)
            precondition(!check.complete && check.covered == 95 && totals[.unresolved] == 5 && totals[.anbar] == 15 && totals[.otherBanks] == 30 && totals[.rafidain] == 50)
            print("PASS distribution, unresolved outside export, selected errors and account conflicts, incomplete approval")
            print("PASS monthly cancellation, fund items, CSV and conflicting account")
        }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let schema = Schema([PayrollMonth.self, Employee.self, Deduction.self, StaffMember.self])
        func database() throws -> ModelContainer {
            try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        }
        try await restoreComparison(root, current: database(), incoming: database())
        do {
            let isolated = BackupActor(modelContainer: try database())
            let day = Date(timeIntervalSinceReferenceDate: 815000000)
            let entry = BankReconciliation.Movement(date: day, description: "اختبار", amount: 55000, direction: .credit, matched: true)
            var period = BankReconciliation.Period(month: "تشرين الثاني 2026", start: day, end: day)
            period.movements = [entry]
            let ledger = try JSONEncoder().encode(BankReconciliation.Ledger(periods: [period]))
            let plist = try PropertyListSerialization.data(fromPropertyList: ledger, format: .binary, options: 0)
            let (bankOnly, info) = try await isolated.export(settings: [BankReconciliation.settingsKey: plist], progress: nil)
            defer { BackupFormat.removeExport(bankOnly) }
            precondition(!info.hasData)
            let folder = try await Restore.extractForRestore(bankOnly)
            defer { try? FileManager.default.removeItem(at: folder) }
            try await BackupActor.rehearseUpload(from: folder)
            let restored = try await isolated.restore(from: folder, progress: nil, validateOnly: true)
            precondition(restored[BankReconciliation.settingsKey] == plist)
            if let out = ProcessInfo.processInfo.environment["BANK_ONLY_TEST_ZIP"] {
                try FileManager.default.copyItem(at: bankOnly, to: URL(fileURLWithPath: out))
            }
            try Data("{}".utf8).write(to: folder.appendingPathComponent("settings.json"))
            do { try info.requireContents(in: folder); fatalError("accepted empty ledger") } catch BackupError.emptyRestore {}
            let storage = root.appendingPathComponent("نسخ قبل الاسترجاع")
            let tmp = root.appendingPathComponent("copy.zip")
            try FileManager.default.copyItem(at:bankOnly,to:tmp)
            do { _ = try RestoreInventory.keepExport(tmp,in:bankOnly); fatalError("file used as destination folder") } catch {}
            let kept = try RestoreInventory.keepExport(tmp,in:storage)
            let verified = try RestoreInventory.hashFile(kept) == RestoreInventory.hashFile(bankOnly)
            precondition(verified)
            let reopened = try await Restore.extractForRestore(kept)
            defer { try? FileManager.default.removeItem(at:reopened) }
            try await BackupActor.rehearseUpload(from:reopened)
            print("PASS verified safety copy, failed destination leaves input, successful reopen")
            print("PASS bank-only credit, rehearsal and rejection of empty settings")
        }
        do {
            let p = SalaryTrust.Payment(id: UUID().uuidString, amount: 250, bookNumber: "123", bookDate: "2026-12-15", note: "")
            var q = p
            q.id = UUID().uuidString
            let row = SalaryTrust.Entry(id: UUID().uuidString, name: "منتسب تجريبي", rank: "", workplace: "", year: 2026, month: 11, amount: 500, caseStatus: "", note: "", importedStatus: "", legacyPaid: false, reviewPending: false, payments: [p])
            var original = SalaryTrust.Ledger(entries: [row])
            let before = try SalaryTrust.encode(original)
            do {
                let report = TransferBookCoverage(required: 100, rows: [.init(id: "a", title: "أ", expected: 100, current: 60, deferred: 40)], warnings: [])
                var audit = ApprovalChecks()
                audit.salary(row.name, 20)
                audit.deduction(row.name, 20)
                audit.cash(row.name, 500)
                audit.finish(period: 202611, ledger: before)
                precondition(audit.notices.isEmpty && audit.blockers(report).isEmpty)
                precondition(!audit.blockers(report, failures: ["CSV"]).isEmpty)
                var warning = ApprovalChecks()
                warning.cash(row.name, 400)
                warning.finish(period: 202611, ledger: before)
                precondition(warning.notices.count == 1 && warning.blockers(report).isEmpty)
                var old = ApprovalChecks()
                old.cash(row.name, 10)
                old.finish(period: 202610, ledger: Data())
                precondition(old.notices.isEmpty)
                var offset = ApprovalChecks()
                offset.salary("أول", 50)
                offset.salary("ثاني", 60)
                offset.deduction("أول", 60)
                offset.deduction("ثاني", 50)
                offset.finish(period: 202611, ledger: Data())
                precondition(offset.blockers(report).count == 3)
                var duplicate = ApprovalChecks()
                duplicate.salary(row.name, 20)
                duplicate.salary(row.name, 20)
                duplicate.deduction(row.name, 40)
                duplicate.deduction("غائب", 5)
                duplicate.finish(period: 202611, ledger: Data())
                precondition(duplicate.errors.count == 4)
                func names(_ second: String = "٥٦٧٨", _ total: Double = 250000, _ decisions: Data? = nil,
                           period: Int = 202612, swapped: Bool = false) -> ApprovalChecks {
                    var a = ApprovalChecks()
                    a.salary("منتسب تجريبي", swapped ? 150000 : 100000, unified: "1234", rank: "رتبة", workplace: "قسم")
                    a.salary("منتسب تجريبي", swapped ? 100000 : 150000, unified: second, rank: "رتبة", workplace: "قسم")
                    a.deduction("منتسب تجريبي", total, title: "جهة")
                    a.finish(period: period, ledger: Data(), decisions: decisions)
                    return a
                }
                func checkExact(_ second: String, separate: Bool) -> ApprovalChecks {
                    var a = ApprovalChecks()
                    a.salary("أحمد محمد علي حسن", 100000, unified: "1001")
                    a.salary(second, 150000, unified: "1002")
                    a.deduction("احمد محمد علي حسن", separate ? 100000 : 250000, title: "جهة")
                    if separate { a.deduction(second, 150000, title: "جهة") }
                    a.finish(period: 202612, ledger: Data())
                    return a
                }
                let close = checkExact("أحمد محمد علي حسين", separate: true)
                precondition(close.reviews.isEmpty && close.errors.isEmpty)
                let exact = checkExact("احمد  محمد علي حسن", separate: false)
                precondition(exact.reviews.count == 1 && exact.errors.count == 1)
                print("PASS full normalized name only, one-letter difference stays separate")
                let group = names()
                precondition(group.reviews.count == 1 && group.errors.count == 1 && !group.reviews[0].confirmed)
                let token = group.reviews[0].id
                let accepted = try JSONEncoder().encode(["202612":[token]])
                let cleared = names("5678", 250000, accepted)
                precondition(cleared.blockers(report).isEmpty && cleared.reviews[0].confirmed)
                for invalid in ["", "٠", "1234", "٠١٢٣٤", "ABC"] {
                    let failure = names(invalid, 250000, accepted)
                    precondition(!failure.errors.isEmpty && failure.reviews.isEmpty)
                }
                precondition(names("5678", 249999, accepted).reviews.isEmpty)
                precondition(!names("5678", 250000, accepted, period: 202611).errors.isEmpty)
                precondition(!names("5678", 250000, accepted, swapped: true).errors.isEmpty)
                print("PASS repeated names, group-only confirmation, number validation, amount and month binding", token)
                var bad = report
                bad.rows[0].current -= 10
                bad.rows.append(.init(id: "b", title: "ب", current: 10))
                precondition(bad.covered == bad.required && !warning.blockers(bad).isEmpty)
                print("PASS approval checks including offsets, payment, warning, split, missing file and history")
            }
            original.entries[0].payments.append(q)
            let recent = try SalaryTrust.cancelling(original, entryID: row.id, paymentID: p.id, reason: "تصحيح تجريبي")
            let now = try SalaryTrust.encode(recent)
            let older = try PropertyListSerialization.data(fromPropertyList: before, format: .binary, options: 0)
            let isolated = BackupActor(modelContainer: try database())
            let (archive, _) = try await isolated.export(settings: [SalaryTrust.settingsKey: older], progress: nil)
            defer { BackupFormat.removeExport(archive) }
            let folder = try await Restore.extractForRestore(archive)
            defer { try? FileManager.default.removeItem(at: folder) }
            let proposed = try await isolated.restore(from: folder, progress: nil, validateOnly: true)
            let ios = try TrustRestoreReview.unpack(proposed[SalaryTrust.settingsKey])
            let mac = try TrustRestoreReview.ledger(at: archive)
            precondition(mac == before && ios == before)
            for incoming in [ios, mac] {
                let report = try TrustRestoreReview(current: now, incoming: incoming)
                precondition(report.payments.count == 1 && report.cancellations.count == 1)
                precondition(report.details.contains(row.name) && report.details.contains("تصحيح تجريبي") && report.details.contains("2026-12-15"))
                let unchanged = try TrustRestoreReview(current: now, incoming: now)
                precondition(!unchanged.needsDecision)
                let accepted = try await isolated.restore(from: folder, progress: nil)
                let selected = try TrustRestoreReview.unpack(accepted[SalaryTrust.settingsKey])
                precondition(selected == before)
            }
            var changed = recent
            changed.entries[0].payments[0].amount = 150
            let delta = try TrustRestoreReview(current: now, incoming: SalaryTrust.encode(changed))
            precondition(delta.payments.count == 1 && delta.cancellations.isEmpty)
            var legacy = row
            legacy.legacyPaid = true
            legacy.payments = []
            legacy.importedPaymentDate = "2026-12-01"
            let lost = try TrustRestoreReview(current: SalaryTrust.encode(.init(entries: [legacy])), incoming: nil)
            precondition(lost.payments.count == 1 && lost.details.contains("2026-12-01"))
            do {
                _ = try TrustRestoreReview(current: now, incoming: Data([0]))
                fatalError("invalid ledger treated as empty")
            } catch {}
            print("PASS trust restore, equal totals with different payments, cancellation reversal, changed and legacy payments, invalid and identical ledgers")
        }
        try verifyGrowingRefundHistory(at: root)
        if let input = ProcessInfo.processInfo.environment["TRUST_STATUS_INPUT"],
           let output = ProcessInfo.processInfo.environment["TRUST_STATUS_OUTPUT"] {
            let folder = try await Restore.extractForRestore(URL(fileURLWithPath: input))
            defer { try? FileManager.default.removeItem(at: folder) }
            let actor = BackupActor(modelContainer: try database())
            var settings = try await actor.restore(from: folder, progress: nil)
            let raw = try PropertyListSerialization.propertyList(from: settings[SalaryTrust.settingsKey]!, format: nil) as! Data
            let ledger = try SalaryTrust.decode(raw)
            let entry = ledger.entries.first!
            precondition(ledger.entries.count == 1 && entry.automaticCash == true && entry.caseStatus == "مراجعة" && entry.note.isEmpty)
            settings[SalaryTrust.settingsKey] = try PropertyListSerialization.data(fromPropertyList: SalaryTrust.encode(ledger), format: .binary, options: 0)
            let (file, _) = try await actor.export(settings: settings, progress: nil, validateForTransfer: true)
            defer { BackupFormat.removeExport(file) }
            try FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: output))
            print("PASS restore and re-export protected automatic cash")
            return
        }
        if let input = ProcessInfo.processInfo.environment["PREFERENCES_FROM_WINDOWS"],
           let output = ProcessInfo.processInfo.environment["PREFERENCES_FOR_WINDOWS"] {
            let folder = try await Restore.extractForRestore(URL(fileURLWithPath: input))
            defer { try? FileManager.default.removeItem(at: folder) }
            let container = try database()
            let actor = BackupActor(modelContainer: container)
            var settings = try await actor.restore(from: folder, progress: nil)
            func value(_ key: String) throws -> Any? {
                guard let data = settings[key] else { return nil }
                return try PropertyListSerialization.propertyList(from: data, format: nil)
            }
            let separateTrust = try Data(contentsOf: folder.appendingPathComponent(BackupFormat.trustFile))
            let onDisk = try JSONDecoder().decode([String: Data].self, from: Data(contentsOf: folder.appendingPathComponent("settings.json")))
            precondition(onDisk[SalaryTrust.settingsKey] == nil && separateTrust == settings[SalaryTrust.settingsKey])
            let contractMonth = "تشرين الثاني 2026"
            let settled = try ContractSettlement.decode(try value(ContractSettlement.key) as? Data)
            let editions = try ContractArchive.decode(try value(ContractArchive.key) as? Data)
            precondition(settled[contractMonth]?.actual == 85000 && settled[contractMonth]?.approvedRows?.first?.nominal == 500002)
            precondition(editions.approvals[contractMonth]?.first?.approvedRows?.first?.withheld == 25000)
            // بيانات دفتر صحيحة مع حشو JSON لاختبار الانتقال عند حد الملف القديم.
            var padded = try value(SalaryTrust.settingsKey) as! Data
            padded.append(Data(repeating: 32, count: 64_000_001 - padded.count))
            var grownSettings = settings
            let largeTrust = try PropertyListSerialization.data(fromPropertyList: padded, format: .binary, options: 0)
            grownSettings[SalaryTrust.settingsKey] = largeTrust
            let (grownFile, grownManifest) = try await actor.export(settings: grownSettings, progress: nil)
            defer { BackupFormat.removeExport(grownFile) }
            let grownFolder = try await Restore.extractForRestore(grownFile)
            defer { try? FileManager.default.removeItem(at: grownFolder) }
            let grown = try await actor.restore(from: grownFolder, progress: nil, validateOnly: true)
            let marker = try Data(contentsOf: grownFolder.appendingPathComponent(BackupFormat.trustFile))
            precondition(grownManifest.version == 17 && marker.isEmpty && grown[SalaryTrust.settingsKey] == largeTrust)
            print("PASS segmented salary trust restored byte-for-byte beyond 64 MB")
            var trust = try SalaryTrust.decode(try value(SalaryTrust.settingsKey) as! Data)
            precondition(trust.entries.count == 2 && trust.entries[0].amount == 3600 && trust.entries[0].importedPaymentDate == "2026/11/12")
            precondition(trust.entries[0].locallyManaged == true && trust.entries[0].paid == 1200 && trust.entries[0].remaining == 2400)
            precondition(trust.entries[1].month == 10 && trust.entries[1].remaining == 600)
            trust = try SalaryTrust.recordingPayments(in: trust, personID: ArabicText.matchKey(trust.entries[0].name),
                amounts: [trust.entries[0].id: 2400, trust.entries[1].id: 100])
            settings[SalaryTrust.settingsKey] = try PropertyListSerialization.data(fromPropertyList: SalaryTrust.encode(trust), format: .binary, options: 0)
            var csv = try BankCSVLibrary.read(try value(BankCSVLibrary.key) as? Data)
            precondition(csv.batches.count == 1 && csv.batches[0].name == "دفعة من ويندوز" && csv.batches[0].rows[0].amount == 1200)
            csv.batches[0].name = "دفعة معدلة على الآيفون"
            csv.batches[0].rows[0].amount = 2200
            settings[BankCSVLibrary.key] = try PropertyListSerialization.data(fromPropertyList: JSONEncoder().encode(csv), format: .binary, options: 0)
            let deviceKeys = ["appAppearance", "homePinnedWorkItems", "appNumerals", "windowsContentTextLevel", "appTextSize"]
            precondition(deviceKeys.allSatisfy { onDisk[$0] == nil && settings[$0] == nil })
            // افتح دفعة الحاسبة من سجل الإعادات المستعاد، وأضف دفعة ثانية قبل إعادة التصدير.
            let draftURL = RefundStorage.local.root.appendingPathComponent("draft.json")
            var draft = try JSONSerialization.jsonObject(with: Data(contentsOf: draftURL)) as! [String: Any]
            var draftRows = draft["rows"] as! [[String: Any]]
            precondition(draftRows.count == 1 && draftRows[0]["amount"] as? String == "1750")
            draftRows[0]["amount"] = "2100"
            draft["rows"] = draftRows
            try JSONSerialization.data(withJSONObject: draft).write(to: draftURL, options: .atomic)
            let history = RefundStorage.local.root.appendingPathComponent("history")
            let first = history.appendingPathComponent("ABC00000-0000-4000-8000-000000000001.json")
            var batch = try JSONSerialization.jsonObject(with: Data(contentsOf: first)) as! [String: Any]
            var rows = batch["rows"] as! [[String: Any]]
            precondition(rows.count == 1 && rows[0]["amount"] as? String == "1500")
            let secondID = "ABC00000-0000-4000-8000-000000000002"
            rows[0]["amount"] = "2450"
            batch["rows"] = rows
            batch["batchID"] = secondID
            try JSONSerialization.data(withJSONObject: batch).write(to: history.appendingPathComponent(secondID + ".json"), options: .atomic)
            let (file, _) = try await actor.export(settings: settings, progress: nil, validateForTransfer: true)
            try FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: output))
            print("PASS restored Windows accounting data independently of device preferences")
            return
        }
        if let fixture = ProcessInfo.processInfo.environment["MERGED_WORKSPACE_ARCHIVE"] {
            var stage = "extract"
            do {
                let folder = try await Restore.extractForRestore(URL(fileURLWithPath: fixture))
                stage = "validate and apply"
                let target = try database()
                let settings = try await BackupActor(modelContainer: target).restore(from: folder, progress: nil)
                let manifest = try JSONDecoder().decode(BackupFormat.Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
                stage = "check restored values"
                guard settings[BankReconciliation.settingsKey] != nil, manifest.employees == 1, manifest.deductions == 40, manifest.refundBatchCount == 1, manifest.books == 1 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
            } catch {
                FileHandle.standardError.write(Data("Merged archive \(stage) failed: \(error) · \(error.localizedDescription)\n".utf8))
                exit(1)
            }
            let dir = URL(fileURLWithPath: fixture).deletingLastPathComponent()
            let target = try database()
            let actor = BackupActor(modelContainer: target)
            let legacyFolder = try await Restore.extractForRestore(dir.appendingPathComponent("legacy-preferences.zip"))
            defer { try? FileManager.default.removeItem(at: legacyFolder) }
            let legacy = try await actor.restore(from: legacyFolder, progress: nil)
            precondition(legacy["homePinnedWorkItems"] == nil && legacy["appAppearance"] == nil && legacy["homeTileLayout"] == nil)
            precondition(legacy[BankReconciliation.settingsKey] != nil)
            for name in ["embedded-trust", "separate-trust", "merged-separate-trust"] {
                let input = dir.appendingPathComponent(name + ".zip")
                let folder = try await Restore.extractForRestore(input)
                defer { try? FileManager.default.removeItem(at: folder) }
                let restored = try await actor.restore(from: folder, progress: nil)
                let raw = try PropertyListSerialization.propertyList(from: restored[SalaryTrust.settingsKey]!, format: nil) as! Data
                let ledger = try SalaryTrust.decode(raw)
                precondition(ledger.entries.count == 1 && ledger.entries[0].amount == 4800 && ledger.entries[0].bookIds?.count == 1)
                let (exported, manifest) = try await actor.export(settings: restored, progress: nil)
                defer { BackupFormat.removeExport(exported) }
                let measured = try BackupSizes.read(exported)
                precondition(manifest.version == 15 && (measured.trust ?? 0) > 0)
                let checked = try await Restore.extractForRestore(exported)
                defer { try? FileManager.default.removeItem(at: checked) }
                let reread = try await actor.restore(from: checked, progress: nil, validateOnly: true)
                precondition(reread[SalaryTrust.settingsKey] == restored[SalaryTrust.settingsKey])
            }
            for name in ["approved", "merged-approved-with-trust"] {
                let folder = try await Restore.extractForRestore(dir.appendingPathComponent(name + ".zip"))
                defer { try? FileManager.default.removeItem(at: folder) }
                let restored = try await actor.restore(from: folder, progress: nil)
                let bytes = try PropertyListSerialization.propertyList(from: restored[BackupFormat.approvalKey]!, format: nil) as! Data
                struct Saved: Decodable {
                    struct File: Decodable { let ext: String; let data: Data }
                    let period: Int; let cancelledAt: Int64?; let files: [File]
                }
                let record = try JSONDecoder().decode([Saved].self, from: bytes)[0]
                let book = try OfficialBookFiles.read()[0]
                let pdf = try Data(contentsOf: OfficialBookFiles.file(book.id, in: OfficialBookFiles.root))
                precondition(record.period == 202611 && record.cancelledAt == nil)
                precondition(record.files.first { $0.ext == "pdf" }?.data == pdf)
                precondition(record.files.first { $0.ext == "csv" }?.data == Data("test,100\r\n".utf8))
                let (exported, manifest) = try await actor.export(settings: restored, progress: nil)
                defer { BackupFormat.removeExport(exported) }
                precondition(manifest.version == 16 && manifest.approvalCount == 1)
                let output = try await Restore.extractForRestore(exported)
                defer { try? FileManager.default.removeItem(at: output) }
                let reread = try await actor.restore(from: output, progress: nil, validateOnly: true)
                precondition(reread[BackupFormat.approvalKey] == restored[BackupFormat.approvalKey])
            }
            for name in ["duplicate-trust", "missing-trust", "wrong-trust-count", "missing-approval", "wrong-approval-count"] {
                do {
                    let folder = try await Restore.extractForRestore(dir.appendingPathComponent(name + ".zip"))
                    defer { try? FileManager.default.removeItem(at: folder) }
                    _ = try await actor.restore(from: folder, progress: nil, validateOnly: true)
                    preconditionFailure("Accepted damaged archive: " + name)
                } catch {}
            }
            print("PASS native Apple restore of merged payroll, deductions, books, refunds and reconciliation")
            // The isolated restore above installs settings/files. Run the remaining reference cases in a fresh invocation.
            return
        }
        if let path = ProcessInfo.processInfo.environment["WINDOWS_EXCHANGE"] {
            let folder = try await Restore.extractForRestore(URL(fileURLWithPath: path))
            defer { try? FileManager.default.removeItem(at: folder) }
            let container = try database()
            let settings = try await BackupActor(modelContainer: container).restore(from: folder, progress: nil)
            let state = try Snapshot(container)
            let archive = try ContractTransferArchive.fromSettings(settings)
            let batch = try archive.records.first!.batch()
            precondition(state.payroll.count == 9 && state.deductions.values.reduce(0, +) == 1500)
            precondition(batch.held == 21_447_110 && batch.parts.flatMap(\.deferred).map(\.amount).reduce(0,+) == 300)
            if let raw = settings[FundingApproval.settingsKey] {
                let data = try PropertyListSerialization.propertyList(from: raw, format: nil) as! Data
                let ledger = try FundingApproval.decode(data)
                precondition(ledger.records.count == 1 && ledger.records[0].snapshot.bankTotal > 0)
                let trustRaw = try PropertyListSerialization.propertyList(from: settings[SalaryTrust.settingsKey]!, format: nil) as! Data
                let trusts = try SalaryTrust.decode(trustRaw)
                precondition(trusts.entries.count == 2 && trusts.entries.reduce(0) { $0 + $1.amount } == 201 && state.staff.count == 1)
                precondition(trusts.entries.allSatisfy { $0.bookIds?.count == 1 } && Set(trusts.entries.flatMap { $0.bookIds ?? [] }).count == 1)
                print("PASS Windows archived expenses, Excel trusts and staff restored with Apple models")
            } else { precondition(!path.hasSuffix("windows-month.zip")) }
            print("PASS Windows archive restored by the production SwiftData BackupActor, including LZFSE deferred batch")
            return
        }
        let storageURL = root.appendingPathComponent("storage-test.sqlite")
        let storageSchema = Schema([PayrollMonth.self, Employee.self, Deduction.self, StaffMember.self, ExecutionAccount.self])
        let diskStore = try ModelContainer(for: storageSchema, configurations: [ModelConfiguration(schema: storageSchema, url: storageURL)])
        let storedEmployee = Employee(month: "2026-01", name: "Fictional", rank: "", workplace: "", netSalary: 0)
        storedEmployee.rawColumnsData = Data(repeating: 0, count: 16000)
        diskStore.mainContext.insert(storedEmployee)
        try diskStore.mainContext.save()
        let pages = try StorageTableUsage.read(storageURL)
        precondition(pages.payroll >= 16000 && pages.staff > 0 && pages.deductions > 0 && pages.accounts > 0)
        try await testContractBatches(database(), destination: database())
        let source = try database(), destination = try database()
        let context = ModelContext(source), encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let headers = (0..<96).map { "عنوان عمود رواتب تجريبي رقم " + String($0) } + ["مكرر", "مكرر", ""]
        var expectedNet = [String: Double](), expectedDeduct = [String: Double]()
        for (m, month) in months.enumerated() {
            let record = PayrollMonth(name: month, employeeCount: count / 2, deductionCount: count / 2)
            record.itemSummaryData = try encoder.encode(["حقل تجريبي": 42 + m])
            context.insert(record)
        }
        var expectedMethods: [String: [Int: Double]] = [:]
        for i in 0..<count {
            let month = months[i % 2], name = "منتسب تجريبي " + String(i / 2)
            let net: Double? = i % 13 == 0 ? nil : Double(400_000 + i) + 0.25
            let amount = Double(11 + i % 499), title = "جهة " + String(i % 7)
            var values = Array(repeating: "", count: headers.count)
            values[i % values.count] = "٠٠١ / \"مبلغ\""
            let raw: Data?
            switch i % 41 {
            case 0: raw = nil
            case 1: raw = Data([0, 123, 255])
            default: raw = try encoder.encode(PayrollColumnSnapshot(headers: i.isMultiple(of: 3) ? headers : headers.reversed(), values: values))
            }
            let method = i % 3
            expectedMethods[month, default: [:]][method, default: 0] += net ?? 0
            let details = ["رقم": String(i), "طريقة الدفع": ["بطاقة","كاش",""][method]]
            var items = [title: amount, "مجموع استقطاعات المصارف": amount, "الرعاية الصحية": 3500,
                         "صندوق شهداء الشرطة": 250, "الضريبة": 500, "الحماية الاجتماعية": 125, "عراق الجوال": 750, "عراق الجوال الإضافي": 250]
            if i < 6 {
                items["الاسمي"] = [60_000_000, 60_000_000, 58_723_001][i / 2]
                items["توقيفات تقاعدية"] = [40_000, 40_000, 45_000][i / 2]
            }
            context.insert(Employee(month: month, name: name, rank: i < 6 ? "عقود" : "موظف", workplace: "قسم تجريبي", netSalary: net,
                                    items: items, details: details, rawColumnsData: raw))
            context.insert(Deduction(month: month, employeeName: name, title: title, amount: amount, note: "تجريبي", rank: "عقود"))
            expectedNet[month, default: 0] += net ?? 0
            expectedDeduct[month + title, default: 0] += amount
        }
        context.insert(StaffMember(name: "سجل وهمي", mother: "", statNumber: "1", unifiedNumber: "", rank: "", status: "", workplace: "", sections: []))
        try context.save()
        let original = try Snapshot(source)
        precondition(original.net == expectedNet && original.deductions == expectedDeduct)
        let manual = ContractOverride(total: 22_000_000, nominal: 178_723_001, retirement: 125_000, count: 3, missing: 0)
        let overrides = try ContractOverrides.setting(nil, month: months[0], value: manual)
        let phoneDomain = "test-phone-" + UUID().uuidString, padDomain = "test-pad-" + UUID().uuidString
        let phone = UserDefaults(suiteName: phoneDomain)!, pad = UserDefaults(suiteName: padDomain)!
        defer { phone.removePersistentDomain(forName: phoneDomain); pad.removePersistentDomain(forName: padDomain) }
        try verifyLedgerFiles(phone, domain: phoneDomain)
        phone.set(overrides, forKey: ContractOverrides.settingsKey)
        phone.set("جهة دافعة تجريبية", forKey: "bankStatementAccountName")
        phone.set("TEST-IBAN", forKey: "bankStatementIBAN")
        phone.set(months[1], forKey: "bankStatementMonth")
        phone.set("health|bankStatement", forKey: "homePinnedWorkItems")
        pad.set("salaryTrust|health", forKey: "homePinnedWorkItems")
        pad.set(months[0], forKey: "bankStatementMonth")
        let amounts = [months[0]: BankManualAmounts(accumulatedLeave: 150, employeeRewards: 250, singleList: 350),
                       months[1]: BankManualAmounts(accumulatedLeave: 125, employeeRewards: 0, singleList: 75)]
        phone.set(try encoder.encode(amounts), forKey: "bankStatementManualAmounts")
        let day = Date(timeIntervalSinceReferenceDate: 800_000_000)
        phone.set(day, forKey: "staffImportedAt")
        phone.set(["importedAt": day, "bytes": 190] as [String: Any], forKey: StaffInfo.sourceSizeKey)
        let movement = BankReconciliation.Movement(date: day, description: "تمويل تجريبي", amount: 750, direction: .credit, matched: true)
        var period = BankReconciliation.Period(month: months[0], start: day, end: day)
        period.movements = [movement]; period.confirmedAt = day
        let draftPeriod = BankReconciliation.Period(month: months[1], start: day, end: day)
        phone.set(try encoder.encode(BankReconciliation.Ledger(periods: [period, draftPeriod])), forKey: BankReconciliation.settingsKey)
        let settings = try BackupFormat.captureSettings(from: phone)
        let book = OfficialBook(id: UUID(), title: "كتاب تجريبي", month: months[0], pages: 4, createdAt: .now, number: "ت/٠٠٧")
        try OfficialBookFiles.write([book])
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let pdf = CGContext(OfficialBookFiles.file(book.id) as CFURL, mediaBox: &box, nil)!
        for _ in 0..<book.pages {
            pdf.beginPDFPage(nil)
            pdf.fill(box)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        let bookData = try Data(contentsOf: OfficialBookFiles.file(book.id))
        let actor = BackupActor(modelContainer: destination)
        let progress = ProgressSink()
        let (url, manifest) = try await BackupActor(modelContainer: source).export(settings: settings, progress: progress)
        precondition(progress.compressed && progress.verified && progress.last == 1)
        defer { BackupFormat.removeExport(url) }
        precondition(manifest.version == 12 && manifest.dataVersion == 6 && manifest.employees == count)
        let exportedBytes = try Data(contentsOf: url)
        let folder = try await Restore.extractForRestore(url)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await actor.restore(from: folder, progress: nil, validateOnly: true)
        let bankPreview = try BankBackupContents.preview(in: folder, version: manifest.version)
        let fullBank = try BankBackupContents(settings: settings)
        precondition(bankPreview.description == fullBank.description)
        let previewFolder = folder.appendingPathComponent("bank-preview-fixture", isDirectory: true)
        try FileManager.default.createDirectory(at: previewFolder, withIntermediateDirectories: true)
        var inlineBank = settings.filter { BankBackupContents.keys.contains($0.key) }
        let ledger = inlineBank.removeValue(forKey: BankReconciliation.settingsKey)!
        try encoder.encode(inlineBank).write(to: previewFolder.appendingPathComponent("settings.json"))
        let bankPart = BackupLedgerPart(kind: "setting", key: BankReconciliation.settingsKey, size: ledger.count)
        let unrelated = BackupLedgerPart(kind: "payroll", key: "2025-01", size: 200)
        try encoder.encode([unrelated, bankPart]).write(to: previewFolder.appendingPathComponent(BackupLedgerPart.indexName))
        try ledger.write(to: previewFolder.appendingPathComponent(bankPart.name(1, 0)))
        let splitPreview = try BankBackupContents.preview(in: previewFolder, version: BackupLedgerPart.version)
        precondition(splitPreview.description == fullBank.description)
        print("PASS bank preview loads inline and split settings without opening unrelated payroll")
        let bytesForUpload = try Data(contentsOf: url)
        precondition(!bytesForUpload.isEmpty && bytesForUpload == exportedBytes)
        print("PASS validated temporary export can be reopened unchanged for upload")
        let details = try JSONDecoder().decode(BackupSizes.self, from: Data(contentsOf: folder.appendingPathComponent(BackupSizes.receipt)))
        let expectedTrustSize = Int64(settings[SalaryTrust.settingsKey]?.count ?? 0)
        precondition(details.total == Int64(bytesForUpload.count) && details.createdAt == manifest.createdAt)
        precondition(details.trustBeforeCompression == expectedTrustSize && details.accounts != nil && details.settings != nil)
        precondition(details.payroll > 0 && details.books > 0 && details.other > 0)
        let definitions = try JSONDecoder().decode([Data].self, from: Data(contentsOf: folder.appendingPathComponent(CompactPayrollBackup.schemaFile)))
        precondition(definitions.count == 2)
        let candidate = try database()
        let staging = folder.appendingPathComponent("installation")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let beforeStaging = try Snapshot(destination)
        let stagedSettings = try await BackupActor(modelContainer: candidate).restore(from: folder, progress: nil, staging: staging)
        let candidateSnapshot = try Snapshot(candidate), stillActive = try Snapshot(destination)
        let stagedBook = try Data(contentsOf: OfficialBookFiles.file(book.id, in: staging.appendingPathComponent("books")))
        precondition(candidateSnapshot == original && stillActive == beforeStaging && stagedSettings == settings && stagedBook == bookData)
        print("PASS private restore can finish while the active store retains its original records")
        let restoredSettings = try await actor.restore(from: folder, progress: nil)
        let restored = try Snapshot(destination)
        let restoredPDF = try Data(contentsOf: OfficialBookFiles.file(book.id))
        let restoredBooks = try OfficialBookFiles.read()
        precondition(restoredBooks == [book])
        precondition(restored == original && restoredSettings == settings && bookData == restoredPDF)
        let preview = try BankBackupContents(settings: restoredSettings)
        precondition(preview.hasPayer && preview.hasIBAN && preview.manualMonths == 2 && preview.periods == 2 && preview.confirmedPeriods == 1)
        precondition(settings["bankStatementMonth"] == nil && settings["homePinnedWorkItems"] == nil)
        var legacySettings = restoredSettings
        legacySettings["homePinnedWorkItems"] = try PropertyListSerialization.data(fromPropertyList: "health|bankStatement", format: .binary, options: 0)
        try BackupFormat.installSettings(legacySettings, in: pad, domain: padDomain)
        let reopened = UserDefaults(suiteName: padDomain)!
        precondition((reopened.dictionary(forKey: StaffInfo.sourceSizeKey)?["bytes"] as? NSNumber)?.intValue == 190)
        legacySettings.removeValue(forKey: StaffInfo.sourceSizeKey)
        try BackupFormat.installSettings(legacySettings, in: pad, domain: padDomain)
        precondition(pad.object(forKey: StaffInfo.sourceSizeKey) == nil)
        let restoredPeriod = try BankReconciliation.decode(reopened.data(forKey: BankReconciliation.settingsKey)!)
        let restoredManual = try JSONDecoder().decode([String: BankManualAmounts].self, from: reopened.data(forKey: "bankStatementManualAmounts")!)
        precondition(reopened.string(forKey: "bankStatementAccountName") == "جهة دافعة تجريبية" &&
                     reopened.string(forKey: "bankStatementIBAN") == "TEST-IBAN" && reopened.string(forKey: "bankStatementMonth") == months[0] &&
                     reopened.string(forKey: "homePinnedWorkItems") == "salaryTrust|health")
        precondition(restoredManual == amounts && restoredPeriod.periods == [period, draftPeriod])
        let empty = try BankBackupContents(settings: [:])
        precondition(!empty.hasPayer && !empty.hasIBAN && empty.manualMonths == 0 && empty.periods == 0)
        print("PASS local ZIP restores payer, IBAN, two months of manual amounts, movements and confirmation into a fresh preferences domain")
        let restoredData = try PropertyListSerialization.propertyList(from: restoredSettings[ContractOverrides.settingsKey]!, format: nil) as! Data
        let restoredOverrides = try ContractOverrides.decode(restoredData)
        precondition(restoredOverrides[months[0]] == manual)
        var bank = BankStatementSummary(month: months[0])
        bank.contractNominal = manual.nominal; bank.contractCount = manual.count; bank.contractRetirement = manual.retirement
        precondition(bank.contractNominalShare == 21_446_761 && bank.contractContribution == 21_571_761)
        bank.manualContractOverride = restoredOverrides[months[0]]
        bank.cardNet = restored.net[months[0]]!; bank.bankDeductions = 4800
        precondition(bank.bankTotal == expectedNet[months[0]]! + 4800 + manual.total)

        let defaults = UserDefaults.standard
        let oldOverride = defaults.object(forKey: ContractOverrides.settingsKey)
        defer { defaults.set(oldOverride, forKey: ContractOverrides.settingsKey) }
        defaults.set(restoredData, forKey: ContractOverrides.settingsKey)
        for database in [source, destination] {
            for month in months {
                let engine=BankStatementEngine(modelContainer:database)
                let start=Date()
                let statement=try await engine.summary(month:month,includingContractPeople:true)
                let fullTime=Date().timeIntervalSince(start)
                let contractStart=Date()
                let contracts=try await engine.summary(month:month,includingContractPeople:true,contractsOnly:true)
                let contractTime=Date().timeIntervalSince(contractStart)
                precondition(contracts.contractPeople == statement.contractPeople && contracts.contractContribution == statement.contractContribution)
                precondition(contracts.payrollCount == statement.payrollCount && contracts.contractCount == statement.contractCount &&
                             contracts.missingContractNominal == statement.missingContractNominal && contracts.contractRetirement == statement.contractRetirement)
                print("Contract roster test, payroll rows=\(contracts.payrollCount), contract rows=\(contracts.contractPeople.count), full=\(fullTime)s, contracts=\(contractTime)s")
                let perMonth = Double(count / 2)
                let expectedExecution = expectedDeduct.filter { $0.key.hasPrefix(month) }.values.reduce(0, +)
                let expectedContribution = month == months[0] ? 22_000_000.0 : 21_571_761.0
                precondition(statement.cashNet == expectedMethods[month]![1] && statement.cardNet == expectedMethods[month]![0])
                precondition(statement.unclassifiedNet == expectedMethods[month]![2] && statement.netSalary == expectedNet[month])
                precondition(statement.executionMatched && statement.executionCount == count / 2 && statement.executionDeductions == expectedExecution)
                precondition(statement.contractNominalShare == 21_446_761 && statement.contractContribution == expectedContribution)
                precondition(statement.breakdown["الرعاية الصحية"] == 3500 * perMonth && statement.breakdown["شركة عراق الجوال"] == 1000 * perMonth)
                let expectedTotal = expectedNet[month]! + expectedExecution + (3500 + 250 + 500 + 125 + 1000) * perMonth + expectedContribution
                precondition(statement.bankTotal == expectedTotal)
                let gross = statement.breakdown["شركة عراق الجوال"]!
                let taxMonth = try MobileTaxMonth.fromFood(gross, period: 202612, judicial: nil)
                let split = FoodContractReport.Split(total: gross)
                precondition(taxMonth.gross == Decimal(1000 * perMonth) && taxMonth.tax == Decimal(split.tax) && taxMonth.company == Decimal(split.company))
                precondition(split.fund == 48_000 && split.tax == 27_936 && split.company == 1_524_064)
            }
        }
        for (nominal, rounded) in [(0.0, 0.0), (124, 15), (125, 15), (126, 16), (178_723_001, 21_446_761)] {
            var example = BankStatementSummary(month: months[0]); example.contractNominal = nominal
            precondition(example.contractNominalShare == rounded)
        }
        print("Production bank statements match independent cash, card, unclassified, deductions, company split, contract rounding, manual overrides and grand totals before and after restore.")

        let rowsURL = folder.appendingPathComponent("employees.jsonl")
        let rows = try Data(contentsOf: rowsURL)
        let headerURL = folder.appendingPathComponent(CompactPayrollBackup.schemaFile)
        let goodHeaders = try Data(contentsOf: headerURL)
        let manifestURL = folder.appendingPathComponent("manifest.json")
        let goodManifest = try Data(contentsOf: manifestURL)
        func rejectRestore() async throws {
            await rejected { _ = try await actor.restore(from: folder, progress: nil) }
            let unchanged = try Snapshot(destination)
            precondition(unchanged == original)
        }
        var damaged = manifest; damaged.payrollDigest = Data(repeating: 0, count: 32)
        try encoder.encode(damaged).write(to: manifestURL); try await rejectRestore()
        let rejectedStage = folder.appendingPathComponent("invalid-staging", isDirectory: true)
        try FileManager.default.createDirectory(at: rejectedStage, withIntermediateDirectories: true)
        let rejectedCandidate = try database()
        await rejected {
            _ = try await BackupActor(modelContainer: rejectedCandidate).restore(from: folder, progress: nil, staging: rejectedStage)
        }
        let activeAfterRejection = try Snapshot(destination)
        precondition(activeAfterRejection == original)
        precondition(!FileManager.default.fileExists(atPath: rejectedStage.appendingPathComponent("accounts").path))
        print("PASS wrong payroll fingerprint rejects private staging before activation")
        try goodManifest.write(to: manifestURL)
        try encoder.encode(Array(definitions.reversed())).write(to: headerURL); try await rejectRestore()
        try FileManager.default.removeItem(at: headerURL); try await rejectRestore()
        try goodHeaders.write(to: headerURL)
        var alteredRows = rows
        let boundary = alteredRows.firstIndex(of: 10)!
        var first = try JSONDecoder().decode(BackupFormat.EmployeeRecord.self, from: alteredRows.prefix(upTo: boundary))
        first.net = (first.net ?? 0) + 1
        alteredRows.replaceSubrange(..<boundary, with: try encoder.encode(first))
        try alteredRows.write(to: rowsURL); try await rejectRestore()
        try rows.dropFirst(boundary + 1).write(to: rowsURL); try await rejectRestore()
        try rows.write(to: rowsURL)

        let deductionURL = folder.appendingPathComponent("deductions.jsonl")
        let goodDeductions = try Data(contentsOf: deductionURL)
        let end = goodDeductions.firstIndex(of: 10)!
        var deduction = try JSONDecoder().decode(BackupFormat.DeductionRecord.self, from: goodDeductions[..<end])
        deduction.amount = (deduction.amount ?? 0) + 1
        var changedDeductions = try encoder.encode(deduction)
        changedDeductions.append(goodDeductions[end...])
        try changedDeductions.write(to: deductionURL); try await rejectRestore()
        try goodDeductions.write(to: deductionURL)
        let pdfURL = OfficialBookFiles.file(book.id, in: folder.appendingPathComponent("books"))
        try (bookData + Data("\n".utf8)).write(to: pdfURL); try await rejectRestore()
        try bookData.write(to: pdfURL)
        let settingsURL = folder.appendingPathComponent("settings.json")
        let goodSettings = try Data(contentsOf: settingsURL)
        try Data("{}".utf8).write(to: settingsURL); try await rejectRestore()
        try goodSettings.write(to: settingsURL)
        // نبني نسخة قديمة كاملة من سجلات SwiftData الأصلية ثم نسترجعها عبر المسار المعتاد.
        let firstBytes = try Data(contentsOf: url)
        let (otherCandidate, _) = try await BackupActor(modelContainer: source).export(settings: settings, progress: nil)
        precondition(url != otherCandidate && url.lastPathComponent == otherCandidate.lastPathComponent)
        BackupFormat.removeExport(otherCandidate)
        let keptBytes = try Data(contentsOf: url)
        precondition(keptBytes == firstBytes && !FileManager.default.fileExists(atPath: otherCandidate.path))
        let sizes = try BackupSizes.read(url)
        let archive = try Archive(url: url, accessMode: .read)
        let files = try CheckedArchive.Index(archive).entries.map(\.path)
        let extraEntries = [sizes.months, sizes.accounts, sizes.refunds, sizes.settings].compactMap { $0 }.reduce(0, +)
        precondition(sizes.total == sizes.payroll + sizes.deductions + sizes.staff + sizes.books + sizes.other + extraEntries)
        precondition(sizes.payroll > 0 && sizes.books > 0 && sizes.deductions > 0)
        var oldRows = Data()
        for e in try context.fetch(FetchDescriptor<Employee>()) {
            let r = BackupFormat.EmployeeRecord(month: e.month, name: e.name, rank: e.rank, workplace: e.workplace, net: e.netSalary, items: e.itemsData, details: e.detailsData, rawColumns: e.rawColumnsData)
            oldRows.append(try encoder.encode(r)); oldRows.append(10)
        }
        try oldRows.write(to: rowsURL)
        var legacy = manifest
        legacy.version = 6; legacy.contentVersion = nil; legacy.payrollDigest = nil; legacy.supportingDigest = nil
        try encoder.encode(legacy).write(to: manifestURL)
        let legacyURL = root.appendingPathComponent("legacy.zip")
        do {
            let zip = try Archive(url: legacyURL, accessMode: .create)
            for path in files where path != CompactPayrollBackup.schemaFile {
                try zip.addEntry(with: path, relativeTo: folder, compressionMethod: .deflate)
            }
        }
        let oldDir = try await Restore.extractForRestore(legacyURL)
        defer { try? FileManager.default.removeItem(at: oldDir) }
        _ = try await actor.restore(from: oldDir, progress: nil)
        let oldRestored = try Snapshot(destination)
        precondition(oldRestored == original)
        let oldSizes = try BackupSizes.read(legacyURL)
        precondition(sizes.total < oldSizes.total)
        print("Verified \(count) payroll and \(count) deduction rows, two months, duplicate/empty columns, independent totals, manual contract amount, PDF, legacy restore and corrupted hashes, amounts, headers, rows, PDFs and settings. ZIP bytes old=\(oldSizes.total) compact=\(sizes.total); payroll bytes before ZIP old=\(oldRows.count) compact=\(rows.count + goodHeaders.count)")
        let saving = root.appendingPathComponent("Saved")
        try FileManager.default.createDirectory(at: saving, withIntermediateDirectories: true)
        let target = saving.appendingPathComponent(BackupFormat.fileName())
        try FileManager.default.copyItem(at: legacyURL, to: target)
        let previousBytes = try Data(contentsOf: target)
        await rejected { try Restore.replaceVerifiedArchive(url, size: sizes.total + 1, manifest: manifest, at: target) }
        let afterFailure = try Data(contentsOf: target)
        precondition(afterFailure == previousBytes)
        var incomplete = manifest; incomplete.months = []
        await rejected { try Restore.replaceVerifiedArchive(url, size: sizes.total, manifest: incomplete, at: target) }
        let afterRefusal = try Data(contentsOf: target)
        precondition(afterRefusal == previousBytes)
        try Restore.replaceVerifiedArchive(url, size: sizes.total, manifest: manifest, at: target)
        let names = try FileManager.default.contentsOfDirectory(atPath: saving.path)
        let candidateBytes = try Data(contentsOf: url), savedBytes = try Data(contentsOf: target)
        precondition(names == [BackupFormat.fileName()] && savedBytes == candidateBytes)
        print("Coordinated replacement preserves the existing ZIP on two failure paths and writes one verified file on success.")
        let refunds = RefundStorage.local.root
        let history = refunds.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        let draft = refunds.appendingPathComponent("draft.json")
        let batch = history.appendingPathComponent(UUID().uuidString + ".json")
        let draftData = try encoder.encode(RefundSnapshot(source: "مسودة تجريبية"))
        let batchData = try encoder.encode(RefundSnapshot(source: "دفعة تجريبية"))
        let invalid = RefundSnapshot(source: "تاريخ خارج النطاق", date: Date(timeIntervalSinceReferenceDate: 1e25))
        try encoder.encode(invalid).write(to: draft)
        do {
            _ = try RefundBackup.write(from: refunds, to: refunds.appendingPathComponent("invalid.jsonl"))
            preconditionFailure("Invalid refund date was exported")
        } catch let e as CocoaError { precondition(e.code == .fileReadCorruptFile) }
        try draftData.write(to: draft)
        try batchData.write(to: batch)
        let (refundZip, index) = try await BackupActor(modelContainer: source).export(settings: settings, progress: nil)
        defer { BackupFormat.removeExport(refundZip) }
        precondition(index.version == 14 && index.hasRefundDraft == true && index.refundBatchCount == 1)
        let unpacked = try await Restore.extractForRestore(refundZip)
        defer { try? FileManager.default.removeItem(at: unpacked) }
        try FileManager.default.removeItem(at: refunds)
        _ = try await actor.restore(from: unpacked, progress: nil)
        _ = try await actor.restore(from: unpacked, progress: nil)
        let restoredDraft = try Data(contentsOf: draft), restoredBatch = try Data(contentsOf: batch)
        precondition(restoredDraft == draftData && restoredBatch == batchData)
        let refundLines = unpacked.appendingPathComponent(RefundBackup.file)
        try Data("damaged".utf8).write(to: refundLines)
        await rejected { _ = try await actor.restore(from: unpacked, progress: nil) }
        let pristine = try await Restore.extractForRestore(url)
        defer { try? FileManager.default.removeItem(at: pristine) }
        try await BackupActor.rehearseUpload(from: pristine)
        await rejected { try await BackupActor.rehearseUpload(from: unpacked) }
        _ = try await actor.restore(from: pristine, progress: nil)
        let retained = try Data(contentsOf: batch)
        precondition(retained == batchData)
        print("Refund draft and batch ZIP round-trip, repeat restore, legacy preservation and corruption rejection passed.")
        try stressHeaders(root: root)
    }

    static func verifyGrowingRefundHistory(at root: URL) throws {
        let fm = FileManager.default
        let temp = root.appendingPathComponent("growing-history")
        defer { try? fm.removeItem(at: temp) }
        let history = temp.appendingPathComponent("history")
        try fm.createDirectory(at: history, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(RefundSnapshot(source: "دفعة اختبار"))
        let ids = (0..<10_001).map { _ in UUID().uuidString }
        for id in ids { try data.write(to: history.appendingPathComponent(id + ".json")) }
        let lines = temp.appendingPathComponent("records.jsonl")
        let inventory = try RefundBackup.write(from: temp, to: lines)
        precondition(inventory.count == ids.count && !inventory.draft)
        let staged = try RefundBackup.prepare(from: lines, beside: history, count: ids.count, draft: false)
        let restored = staged.appendingPathComponent("history")
        let filenames = try fm.contentsOfDirectory(atPath: restored.path)
        precondition(Set(filenames) == Set(ids.map { $0 + ".json" }))
        for filename in filenames {
            let contents = try Data(contentsOf: restored.appendingPathComponent(filename))
            precondition(contents == data)
        }
        print("PASS 10,001 refund batches restored with all original identifiers and contents")
    }

    static func stressHeaders(root: URL) throws {
        let dir = root.appendingPathComponent("two-payroll-months")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("employees.jsonl")
        try Data().write(to: path)
        let out = try FileHandle(forWritingTo: path)
        var writer = CompactPayrollBackup.Writer()
        let encoder = JSONEncoder()
        let titles = (0..<100).map { "اختبار عمود " + String($0) }
        let raw = try encoder.encode(PayrollColumnSnapshot(headers: titles, values: titles.map { _ in "" }))
        var expectedUnits: [String: Int64] = [:]
        let rows = 52_084
        for i in 0..<rows {
            let month = months[i % 2]
            let units = i % 31 == 0 ? 0 : Int64(8 * (300_000 + i) + i % 8)
            let net: Double? = i % 31 == 0 ? nil : Double(units) / 8
            expectedUnits[month, default: 0] += units
            let record = BackupFormat.EmployeeRecord(month: month, name: "اختبار " + String(i), rank: "", workplace: "", net: net, items: nil, details: nil, rawColumns: raw)
            var line = try encoder.encode(writer.pack(record))
            line.append(10); try out.write(contentsOf: line)
        }
        try out.close()
        precondition(writer.headers.count == 1)
        try encoder.encode(writer.headers).write(to: dir.appendingPathComponent(CompactPayrollBackup.schemaFile))
        let manifest = BackupFormat.Manifest(version: 12, createdAt: .now, months: months, employees: rows, deductions: 0, staff: 0,
                                             contentVersion: 5, payrollDigest: writer.fingerprint.digest)
        var actual: [String: Double] = [:]
        try CompactPayrollBackup.read(in: dir, manifest: manifest) { i, row in
            precondition(row.rawColumns == raw && row.name == "اختبار " + String(i))
            actual[row.month, default: 0] += row.net ?? 0
        }
        precondition(actual == expectedUnits.mapValues { Double($0) / 8 })
        print("Stress: 52,084 salary records across two months verified against independently summed eighth-dinar units.")
    }
}


@MainActor private func restoreComparison(_ root: URL, current: ModelContainer, incoming: ModelContainer) async throws {
    func settings(_ json: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: JSONSerialization.data(withJSONObject: json), format: .binary, options: 0)
    }
    let month = "كانون الأول 2026"
    let person = "اسم تجريبي"
    var first = RestoreInventory(), extended = RestoreInventory()
    let cash = [["id":"a","name":"تجربة"]]
    let more = cash + [["id":"b","name":"إضافة"]]
    func ledger(_ rows: [[String:String]]) throws -> Data {
        try settings(["entries":[],"cashMonths":[["period":202612,"rows":rows] as [String:Any]]])
    }
    try first.settings([RestoreInventory.trustKey:ledger(cash)])
    try extended.settings([RestoreInventory.trustKey:ledger(more)])
    precondition(first.losses(to:extended).isEmpty && extended.losses(to:first).count == 1)
    let index = try JSONSerialization.data(withJSONObject:[["id":UUID().uuidString,"title":"كتاب","month":month]])
    try first.books(index) { _ in Data([1]) }
    try extended.books(index) { _ in Data([2]) }
    precondition(first.losses(to:extended).map(\.title) == ["الكتب المؤرشفة"])
    print("PASS additional trust entry without false loss, missing cash row and replaced book contents")
    let approvals = try settings([["id":"one","month":month,"period":202612,"required":250000] as [String:Any]])
    let changed = try settings([["id":"two","month":month,"period":202612,"required":250000] as [String:Any]])
    let old = try settings(["templates":[["id":"test","title":"نموذج","body":"أ"]]])
    let next = try settings(["templates":[["id":"test","title":"نموذج","body":"ب"]]])
    let bank = try settings(["periods":[["id":"p","month":month,"confirmedAt":100,"movements":[["id":"payment","amount":300,"description":"سند"]] ] as [String:Any]]])
    let settings1 = ["monthlyTransferApprovalsV1":approvals,"bankReconciliations":bank,"customTransferTemplatesV1":old]
    let settings2 = ["monthlyTransferApprovalsV1":changed,"customTransferTemplatesV1":next]
    let ac = SavedExecutionAccount(entity: "جهة تجريبية", iban:"IQ06TEST123000000000001", branch:"فرع", swift:"")
    let ac2 = SavedExecutionAccount(entity: ac.entity, iban:"IQ76TEST123000000000002", branch:"فرع", swift:"")
    let folder = root.appendingPathComponent("review-fixture")
    let original = BackupActor(modelContainer: current)
    let other = BackupActor(modelContainer: incoming)
    func insert(_ db: ModelContainer, name: String, amount: Double) throws {
        db.mainContext.insert(Employee(month:month,name:name,rank:"رتبة",workplace:"قسم",netSalary:amount))
        db.mainContext.insert(Deduction(month:month,employeeName:name,title:"جهة",amount:amount,note:""))
        try db.mainContext.save()
    }
    try insert(current,name:person,amount:100)
    let a = try await original.restoreInventory(settings:settings1,accounts:ExecutionAccountStore.encode([ac]),books:folder)
    let b = try await other.restoreInventory(settings:settings2,accounts:ExecutionAccountStore.encode([ac2]),books:folder)
    let review = try TrustRestoreReview(local:a,replacement:b)
    precondition(review.needsDecision && review.details.contains(month) && !review.details.contains(ac.iban))
    for title in ["أشهر الرواتب","أشهر الاستقطاعات","التحويلات المعتمدة","قوالب الكتب","حركات كشف البنك","فترات مطابقة البنك","حسابات الجهات"] {
        precondition(review.sections.contains { $0.title == title },title)
    }
    let same = try TrustRestoreReview(local:a,replacement:a)
    precondition(!same.needsDecision)
    try insert(incoming,name:"بديل",amount:100)
    let replaced = try await other.restoreInventory(settings:settings1,accounts:ExecutionAccountStore.encode([ac]),books:folder)
    precondition(a.losses(to: replaced).count == 2)
    try insert(incoming,name:person,amount:100)
    let extra = try await other.restoreInventory(settings:settings1,accounts:ExecutionAccountStore.encode([ac,SavedExecutionAccount(entity:"جهة ثانية",iban:ac2.iban,branch:ac2.branch,swift:"")]),books:folder)
    precondition(a.losses(to:extra).isEmpty)
    let originalRows = try current.mainContext.fetchCount(FetchDescriptor<Employee>())
    precondition(originalRows == 1)
    print("PASS restore comparison, missing months, equal totals and counts, changed IBAN, templates, approval, bank, identical and additions only")
}
