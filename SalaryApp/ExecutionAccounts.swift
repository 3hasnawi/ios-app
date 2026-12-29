import SwiftUI
import SwiftData
import UIKit

/// النموذج السابق يبقى ضمن مخطط SwiftData حتى تفتح قواعد بيانات الإصدارات المثبّتة.
@Model
final class ExecutionAccount {
    #Index<ExecutionAccount>([\.key])

    var key: String
    var entity: String
    var iban: String
    var branch: String
    var swift: String

    init(entity: String, iban: String, branch: String, swift: String) {
        self.key = ArabicText.normalize(entity)
        self.entity = entity
        self.iban = iban
        self.branch = branch
        self.swift = swift
    }
}

/// عدد الجهات صغير؛ تخزينها كبيانات واحدة يتجنب خلل قراءة النموذج من SwiftData.
nonisolated struct SavedExecutionAccount: Codable, Sendable, Identifiable {
    let entity: String
    let iban: String
    let branch: String
    let swift: String
    var localAccount: String? = nil

    var key: String { ArabicText.normalize(entity) }
    var id: String { key }
}

nonisolated enum ExecutionAccountStore {
    static let storageKey = "executionAccountsData"

    static func decode(_ data: Data) throws -> [SavedExecutionAccount] {
        if data.isEmpty { return [] }
        return try reconciled(JSONDecoder().decode([SavedExecutionAccount].self, from: data))
    }

    static func load() throws -> [SavedExecutionAccount] {
        try decode(UserDefaults.standard.data(forKey: storageKey) ?? Data())
    }

    static func encode(_ rows: [SavedExecutionAccount]) throws -> Data {
        try JSONEncoder().encode(reconciled(rows))
    }

    /// Preserve complementary details in older directories and surface incompatible accounts before saving.
    private static func reconciled(_ rows: [SavedExecutionAccount]) throws -> [SavedExecutionAccount] {
        var result: [SavedExecutionAccount] = []
        var positions: [String: Int] = [:]
        for row in rows {
            guard let index = positions[row.key] else {
                positions[row.key] = result.count
                result.append(row)
                continue
            }
            let prior = result[index]
            func combined(_ a: String, _ b: String, field: String, bankCode: Bool = true) throws -> String {
                if a.isEmpty { return b }
                if b.isEmpty { return a }
                func key(_ value: String) -> String {
                    bankCode ? ArabicText.latinDigits(value).uppercased().filter { !$0.isWhitespace && $0 != "-" } : ArabicText.normalize(value)
                }
                guard key(a) == key(b) else {
                    throw NSError(domain: "ExecutionAccountStore", code: 1, userInfo: [NSLocalizedDescriptionKey:
                        "تعارض في " + field + " بين «" + prior.entity + "» (" + a + ") و«" + row.entity + "» (" + b + "). راجع الحسابين في المصدر ثم أعد المحاولة."])
                }
                return a
            }
            let local = try combined(prior.localAccount ?? "", row.localAccount ?? "", field: "رقم الحساب")
            result[index] = try SavedExecutionAccount(entity: prior.entity,
                iban: combined(prior.iban, row.iban, field: "IBAN"),
                branch: combined(prior.branch, row.branch, field: "الفرع", bankCode: false),
                swift: combined(prior.swift, row.swift, field: "SWIFT"), localAccount: local.isEmpty ? nil : local)
        }
        return result
    }

    static func saveEncoded(_ data: Data) {
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    static func merge(_ rows: [ImportedExecutionAccount]) throws -> (added: Int, updated: Int) {
        var saved = try load()
        var positions = Dictionary(uniqueKeysWithValues: saved.enumerated().map { ($0.element.key, $0.offset) })
        var added = 0, updated = 0
        let incoming = try reconciled(rows.map {
            SavedExecutionAccount(entity: $0.entity, iban: $0.iban, branch: $0.branch, swift: $0.swift, localAccount: $0.localAccount)
        })
        for (indexInFile, row) in incoming.enumerated() {
            let key = row.key
            if let index = positions[key] {
                let previous = saved[index]
                let next = SavedExecutionAccount(entity: row.entity, iban: row.iban.isEmpty ? previous.iban : row.iban,
                    branch: row.branch.isEmpty ? previous.branch : row.branch,
                    swift: row.swift.isEmpty ? previous.swift : row.swift,
                    localAccount: row.localAccount ?? previous.localAccount)
                if previous.entity != next.entity || previous.iban != next.iban || previous.branch != next.branch || previous.swift != next.swift || previous.localAccount != next.localAccount {
                    saved[index] = next
                    updated += 1
                }
            } else {
                positions[key] = saved.count
                saved.append(SavedExecutionAccount(entity: row.entity, iban: row.iban, branch: row.branch, swift: row.swift, localAccount: row.localAccount))
                added += 1
            }
            if let position = positions[key] {
                let merged = saved[position]
                if !merged.iban.isEmpty && !merged.swift.isEmpty && !TransferRules.swiftMatchesIBAN(merged.swift, merged.iban) {
                    throw NSError(domain: "BeneficiaryDirectory", code: 1, userInfo: [NSLocalizedDescriptionKey:
                        tr("السويفت لا يطابق مصرف الآيبان للجهة \(row.entity) (السجل \(indexInFile + 1)).", "SWIFT mismatch for \(row.entity) (record \(indexInFile + 1)).")])
                }
            }
        }
        saveEncoded(try encode(saved))
        return (added, updated)
    }
}

/// صفحة الحسابات الدائمة داخل البيانات المحفوظة، مع البحث والنسخ.
struct ExecutionAccountsView: View {
    @AppStorage(ExecutionAccountStore.storageKey) private var accountData = Data()
    @State private var search = ""
    @State private var adding = false

    private func filteredAccounts(_ accounts: [SavedExecutionAccount]) -> [SavedExecutionAccount] {
        let query = ArabicText.normalize(ArabicText.cleanQuery(search))
        guard !query.isEmpty else { return accounts }
        return accounts.filter { ArabicText.normalize($0.entity).contains(query)
            || ArabicText.normalize($0.branch).contains(query)
            || $0.iban.localizedCaseInsensitiveContains(ArabicText.latinDigits(query)) }
    }

    var body: some View {
        let directory = Result { try ExecutionAccountStore.decode(accountData).sorted { $0.entity.localizedStandardCompare($1.entity) == .orderedAscending } }
        let accounts = (try? directory.get()) ?? []
        let filtered = filteredAccounts(accounts)
        List {
            Section {
                if case let .failure(error) = directory {
                    Text(error.localizedDescription).foregroundStyle(.red)
                } else if accounts.isEmpty {
                    ContentUnavailableView(tr("لم تُستورد حسابات بعد", "No accounts imported"), systemImage: "building.columns",
                                           description: Text(tr("أضف حساباً أو استورد ملف IBAN من الإعدادات.", "Add an account or import an IBAN file from Settings.")))
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    ForEach(filtered) { account in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(account.entity).font(.headline)
                            if !account.branch.isEmpty { Text(account.branch).font(.subheadline).foregroundStyle(.secondary) }
                            if !account.iban.isEmpty { Text(account.iban).font(.subheadline.monospaced()).textSelection(.enabled).privacySensitive() }
                            if let local = account.localAccount { Text(tr("حساب محلي: \(local)", "Local account: \(local)")).font(.caption.monospaced()).privacySensitive() }
                            if !account.swift.isEmpty { Text("SWIFT: \(account.swift)").font(.caption).foregroundStyle(.secondary) }
                        }
                        .padding(.vertical, 5)
                        .appContextMenu(account.entity, icon: "building.columns.fill", detail: account.branch, enabled: !account.iban.isEmpty || account.localAccount != nil) {
                            if !account.iban.isEmpty { ContextAction(tr("نسخ IBAN", "Copy IBAN"), systemImage: "doc.on.doc") { copyToClipboard(account.iban) } }
                            if let local = account.localAccount { ContextAction(tr("نسخ الحساب المحلي", "Copy local account"), systemImage: "doc.on.doc") { copyToClipboard(local) } }
                        }
                    }
                }
            } header: {
                Text(tr("\(Num.format(accounts.count)) جهة", "\(accounts.count) entities"))
            }
        }
        .adaptiveSearchable(text: $search, prompt: tr("ابحث عن جهة أو IBAN", "Search entity or IBAN"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(tr("إضافة حساب", "Add account"), systemImage: "plus") { adding = true }
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack { AddBeneficiaryAccountView(accounts: accounts) }
        }
        .navigationTitle(tr("حسابات جهات التنفيذ", "Execution accounts"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

nonisolated enum BeneficiaryDirectory {
    struct Branch: Equatable { var name = ""; var swift = "" }

    private static func bankBranch(_ iban: String) -> String? {
        guard TransferRules.validIBAN(iban), iban.dropFirst(2).prefix(2).allSatisfy(\.isNumber),
              iban.dropFirst(4).prefix(4).allSatisfy(\.isLetter), iban.suffix(15).allSatisfy(\.isNumber) else { return nil }
        return String(iban.dropFirst(4).prefix(7))
    }
    static func recognize(_ input: String, accounts: [SavedExecutionAccount]) -> Branch? {
        let normalize = TransferLetterCustomValues.normalizedAccount
        guard let key = bankBranch(normalize(input)) else { return nil }
        var match = Branch()
        for account in accounts where bankBranch(normalize(account.iban)) == key {
            let name = account.branch.trimmingCharacters(in: .whitespacesAndNewlines)
            let swift = normalize(account.swift)
            if !name.isEmpty {
                guard match.name.isEmpty || ArabicText.normalize(name) == ArabicText.normalize(match.name) else { return nil }
                match.name = name
            }
            if !swift.isEmpty {
                guard TransferRules.validBIC(swift), swift.hasPrefix(String(key.prefix(4)) + "IQ"),
                      match.swift.isEmpty || match.swift == swift else { return nil }
                match.swift = swift
            }
        }
        return match == Branch() ? nil : match
    }

    static func adding(_ row: SavedExecutionAccount, to accounts: [SavedExecutionAccount]) throws -> [SavedExecutionAccount] {
        func invalid(_ arabic: String, _ english: String) -> NSError {
            NSError(domain: "BeneficiaryDirectory", code: 1, userInfo: [NSLocalizedDescriptionKey: tr(arabic, english)])
        }
        guard TransferRules.safeField(row.entity) else { throw invalid("أدخل اسم الجهة المستفيدة.", "Enter the beneficiary name.") }
        guard !accounts.contains(where: { $0.key == row.key }) else { throw invalid("يوجد حساب محفوظ باسم هذه الجهة.", "An account is already saved for this beneficiary.") }
        guard !row.iban.isEmpty || row.localAccount != nil else { throw invalid("أدخل الآيبان أو الحساب المحلي.", "Enter the IBAN or local account.") }
        guard row.iban.isEmpty || TransferRules.validIBAN(row.iban) else { throw invalid("راجع الآيبان العراقي وأرقام التحقق.", "Check the Iraqi IBAN and its check digits.") }
        guard row.localAccount == nil || TransferRules.individualLocalAccount(row) != nil else { throw invalid("راجع الحساب المحلي ذي ١٥ رقماً ومطابقته للآيبان.", "Check the 15-digit local account and its match with the IBAN.") }
        guard row.swift.isEmpty || TransferRules.validBIC(row.swift) else { throw invalid("راجع رمز SWIFT.", "Check the SWIFT code.") }
        guard row.swift.isEmpty || row.iban.isEmpty || TransferRules.swiftMatchesIBAN(row.swift, row.iban) else {
            throw invalid("رمز SWIFT لا يطابق مصرف الآيبان.", "SWIFT does not match the IBAN bank.")
        }
        return accounts + [row]
    }
}

private struct AddBeneficiaryAccountView: View {
    let accounts: [SavedExecutionAccount]
    @Environment(\.dismiss) private var dismiss
    @State private var entity = ""
    @State private var iban = ""
    @State private var branch = ""
    @State private var swift = ""
    @State private var local = ""
    @State private var suggestion: BeneficiaryDirectory.Branch?
    @State private var error: String?

    var body: some View {
        Form {
            TextField(tr("الجهة المستفيدة", "Beneficiary"), text: $entity)
            Section {
                TextField("IBAN", text: $iban).keyboardType(.asciiCapable).textInputAutocapitalization(.characters)
                    .autocorrectionDisabled().privacySensitive()
                TextField(tr("المصرف والفرع", "Bank and branch"), text: $branch)
                TextField("SWIFT", text: $swift).keyboardType(.asciiCapable).textInputAutocapitalization(.characters).autocorrectionDisabled()
                TextField(tr("الحساب المحلي", "Local account"), text: $local).keyboardType(.numberPad).privacySensitive()
            } footer: {
                if TransferRules.validIBAN(iban) {
                    Text(suggestion == nil ? tr("لم يُحدّد الفرع من الدليل. أدخل بياناته يدوياً.", "Branch not identified. Enter the details manually.")
                         : tr("راجع بيانات الفرع المطابقة في الدليل.", "Review the matching directory details."))
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .onChange(of: iban) {
            let next = BeneficiaryDirectory.recognize(iban, accounts: accounts)
            if branch.isEmpty || branch == suggestion?.name { branch = next?.name ?? "" }
            if swift.isEmpty || swift == suggestion?.swift { swift = next?.swift ?? "" }
            suggestion = next
        }
        .navigationTitle(tr("إضافة حساب", "Add account")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("حفظ", "Save")) { save() }.disabled(entity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
    private func save() {
        guard !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
            error = tr("انتظر انتهاء العملية الجارية ثم احفظ الحساب.", "Wait for the current operation to finish, then save.")
            return
        }
        do {
            let normalize = TransferLetterCustomValues.normalizedAccount
            let number = normalize(local)
            let row = SavedExecutionAccount(entity: entity.trimmingCharacters(in: .whitespacesAndNewlines), iban: normalize(iban),
                branch: branch.trimmingCharacters(in: .whitespacesAndNewlines), swift: normalize(swift), localAccount: number.isEmpty ? nil : number)
            let updated = try BeneficiaryDirectory.adding(row, to: ExecutionAccountStore.load())
            ExecutionAccountStore.saveEncoded(try ExecutionAccountStore.encode(updated))
            BackupManager.shared.markChanged()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
