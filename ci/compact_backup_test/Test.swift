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
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let schema = Schema([PayrollMonth.self, Employee.self, Deduction.self, StaffMember.self])
        func database() throws -> ModelContainer {
            try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        }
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
            print("PASS bank-only credit, rehearsal and rejection of empty settings")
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
