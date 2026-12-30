import Foundation
import CryptoKit

// Keep the portable backup format unchanged. Only local preferences contain
// references. Immutable files also keep the old restore journal usable.
nonisolated enum LedgerFiles {
    static let keys: Set<String> = ["monthlyTransferApprovalsV1", "contractPayrollArchiveV1",
        "contractGuaranteeSettlementsV1", "contractTransferBatchesV1",
        "transferReferenceArchiveData", "accumulatedLeavePaymentsV1"]
    private static let prefix = Data("Mahasibi.local.v1:".utf8)
    private static var root: URL { URL.applicationSupportDirectory.appendingPathComponent("LedgerFiles-v1", isDirectory: true) }
    private static func reference(_ data: Data) -> Data { prefix + Data(SHA256.hash(data: data)) }
    private static func file(_ token: Data) -> URL {
        root.appendingPathComponent(token.suffix(32).map { String(format: "%02x", $0) }.joined())
    }
    static func stage(_ data: Data, key: String) throws -> Data {
        guard keys.contains(key) else { return data }
        guard !data.starts(with: prefix) else { throw CocoaError(.fileReadCorruptFile) }
        if data.isEmpty { return data }
        let token = reference(data)
        let url = file(token)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if (try? Data(contentsOf: url, options: .mappedIfSafe)) != data {
            try data.write(to: url, options: .atomic)
        }
        guard try Data(contentsOf: url, options: .mappedIfSafe) == data else { throw CocoaError(.fileWriteUnknown) }
        return token
    }
    static func resolve(_ value: Data, key: String, verify: Bool = false) throws -> Data {
        guard keys.contains(key), value.starts(with: prefix) else { return value }
        guard value.count == prefix.count + 32 else { throw CocoaError(.fileReadCorruptFile) }
        let data = try Data(contentsOf: file(value), options: .mappedIfSafe)
        if verify && reference(data) != value { throw CocoaError(.fileReadCorruptFile) }
        return data
    }
    static func save(_ data: Data, key: String, defaults: UserDefaults = .standard) throws {
        let token = try stage(data, key: key)
        defaults.set(token, forKey: key)
        guard defaults.synchronize(), defaults.data(forKey: key) == token else { throw CocoaError(.fileWriteUnknown) }
    }
    // Called once on cold start, after recovering an interrupted restore.
    static func checkOnOpen() throws {
        let defaults = UserDefaults.standard
        var live = Set<String>()
        for key in keys {
            guard let token = defaults.data(forKey: key), token.starts(with: prefix) else { continue }
            _ = try resolve(token, key: key, verify: true)
            live.insert(file(token).lastPathComponent)
        }
        guard !live.isEmpty, let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for url in files where !live.contains(url.lastPathComponent) && url.lastPathComponent.count == 64 {
            if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               modified.timeIntervalSinceNow < -86400 { try? FileManager.default.removeItem(at: url) }
        }
    }
}

extension UserDefaults {
    func ledgerData(forKey key: String) -> Data? {
        guard let raw = data(forKey: key) else { return nil }
        // A broken reference must fail decoding rather than look like an empty ledger.
        return (try? LedgerFiles.resolve(raw, key: key)) ?? raw
    }
    func ledgerObject(forKey key: String) throws -> Any? {
        let value = object(forKey: key)
        guard let raw = value as? Data else { return value }
        return try LedgerFiles.resolve(raw, key: key, verify: true)
    }
}

#if os(iOS)
import SwiftUI
@propertyWrapper struct LedgerStorage: DynamicProperty {
    @AppStorage private var token: Data
    private let key: String
    init(wrappedValue: Data, _ key: String) {
        self.key = key
        _token = AppStorage(wrappedValue: wrappedValue, key)
    }
    var wrappedValue: Data { (try? LedgerFiles.resolve(token, key: key)) ?? token }
}
#endif
