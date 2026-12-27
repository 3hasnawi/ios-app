import Foundation
import SwiftData

func tr(_ ar: String, _ en: String) -> String { en }
struct ImportedEmployee { var items: [String: Double] }
// Each fixture uses its own sink on one export actor and inspects it after awaiting the result.
final class ProgressSink: @unchecked Sendable {
    private(set) var last = 0.0
    private(set) var compressed = false
    private(set) var verified = false
    func callAsFunction(_ value: Double) {
        precondition(value + 1e-10 >= last && value <= 1)
        if (0.48..<0.7962).contains(value) { compressed = true }
        if (0.7962..<0.99).contains(value) { verified = true }
        last = value
    }
}
enum Num { static func digits(_ s: String) -> String { s }; static func format(_ n: Int) -> String { String(n) } }
enum AppSettings {
    static let isEnglish = true
    static let languageKey = "language", appearanceKey = "appAppearance", numeralsKey = "appNumerals", textSizeKey = "appTextSize"
}
struct TransferLetterCustomizationStore: Codable {
    static let settingsKey = "templates"
    var hasUnifiedTemplates = false
    func validateUnifiedTemplates() throws {}
}
enum CustomTransferTemplate { static let settingsKey = "custom"; static func decode(_ data: Data) throws -> Data { data } }

enum TransferIssuance { static let settingsKey = "issuance" }
enum TransferReferencePack { static let settingsKey = "references"; static func validateData(_ data: Data) throws -> Data { data } }
enum TransferLetterEntityLinks { static let settingsKey = "links" }
enum TransferHeaderFont { static let boldSettingsKey = "bold", regularSettingsKey = "regular" }
enum ReportSheet { static let headerKey = "report-header"; static func easternDigits(_ text: String) -> String { text } }
enum RestoreSafety { static func prepare(store: URL, includeRefunds: Bool = false) throws { throw CocoaError(.featureUnsupported) } }

struct RefundSnapshot: Codable { let source: String; var date = Date(timeIntervalSinceReferenceDate: 0) }
struct RefundStorage {
    let root: URL
    static var local: Self { Self(root: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("test-refunds")) }
}
enum RefundPayrollSearch {
    static func relinkDraft(in storage: RefundStorage, context: ModelContext) throws {}
}
