import Foundation

nonisolated struct BackupLedgerPart: Codable, Sendable {
    static let version = 17
    static let indexName = "ledger-parts.json"
    static let prefix = "ledger-part-"
    static let chunk = 8_000_000
    let kind: String
    let key: String
    let size: Int
    var count: Int { size > 0 ? 1 + (size - 1) / Self.chunk : 0 }
    func name(_ index: Int, _ piece: Int) -> String { "\(Self.prefix)\(index)-\(piece).bin" }

    static func paths(_ parts: [Self], available: Int) throws -> [String] {
        var paths = [String]()
        for (index, part) in parts.enumerated() {
            guard !part.key.isEmpty, ["setting","payroll","history","settlement"].contains(part.kind),
                  part.size > 0, part.count <= available - paths.count else { throw BackupError.notBackup }
            paths += (0..<part.count).map { part.name(index, $0) }
        }
        return paths
    }

    private static func unwrap(_ raw: Data) throws -> Data {
        guard let data = try PropertyListSerialization.propertyList(from: raw, format: nil) as? Data else { throw BackupError.notBackup }
        return data
    }
    private static func wrap<T: Encodable>(_ value: T) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: JSONEncoder().encode(value), format: .binary, options: 0)
    }
    static func split(_ settings: inout [String:Data], write: (String,Data) throws -> Void) throws -> (parts:[Self], inline:Data) {
        var parts = [Self]()
        func add(_ kind: String, _ key: String, _ data: Data) throws {
            let part = Self(kind:kind,key:key,size:data.count)
            for j in 0..<part.count {
                try Task.checkCancellation()
                let start = j * chunk
                try write(part.name(parts.count,j), part.count == 1 ? data : data.subdata(in:start..<min(data.count,start+chunk)))
            }
            parts.append(part)
        }
        if let raw = settings[ContractSettlement.key] {
            let ledger = try ContractSettlement.decode(unwrap(raw))
            for key in ledger.keys.sorted() { try add("settlement",key,JSONEncoder().encode(ledger[key]!)) }
            settings[ContractSettlement.key] = try wrap([String:ContractSettlement]())
        }
        if let raw = settings[ContractArchive.key] {
            let archive = try ContractArchive.decode(unwrap(raw))
            for key in archive.sources.keys.sorted() { try add("payroll",key,JSONEncoder().encode(archive.sources[key]!)) }
            for key in archive.approvals.keys.sorted() { try add("history",key,JSONEncoder().encode(archive.approvals[key]!)) }
            settings[ContractArchive.key] = try wrap(ContractArchive())
        }
        var remaining = settings.values.reduce(0) { $0 + $1.count }
        for (key,data) in settings.sorted(by:{ $0.value.count > $1.value.count }) {
            if remaining <= 40_000_000 { break }
            if key == ContractSettlement.key || key == ContractArchive.key { continue }
            try add("setting",key,data)
            settings.removeValue(forKey:key)
            remaining -= data.count
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var inline = try encoder.encode(settings)
        if inline.count > 64_000_000 {
            for (key,data) in settings where key != ContractArchive.key && key != ContractSettlement.key {
                try add("setting",key,data)
                settings.removeValue(forKey:key)
            }
            inline = try encoder.encode(settings)
        }
        return (parts,inline)
    }

    static func index(in folder: URL, version: Int) throws -> [Self]? {
        guard version == Self.version else { return nil }
        return try JSONDecoder().decode([Self].self,from:Data(contentsOf:folder.appendingPathComponent(indexName)))
    }
    func readData(in folder: URL, index: Int) throws -> Data {
        var data = Data()
        for pieceIndex in 0..<count {
            try Task.checkCancellation()
            let piece = try Data(contentsOf: folder.appendingPathComponent(name(index, pieceIndex)))
            guard piece.count == min(Self.chunk, size - pieceIndex * Self.chunk) else { throw BackupError.notBackup }
            data.append(piece)
        }
        return data
    }

    static func read(from folder: URL, version: Int) throws -> [String:Data] {
        let parts = try index(in:folder,version:version)
        let decoder = JSONDecoder()
        var settings = try decoder.decode([String:Data].self,from:Data(contentsOf:folder.appendingPathComponent("settings.json")))
        guard let parts else { return settings }
        guard settings[SalaryTrust.settingsKey] == nil else { throw BackupError.notBackup }
        _ = try paths(parts, available: FileManager.default.contentsOfDirectory(atPath: folder.path).count)
        let hasSettlements = settings[ContractSettlement.key] != nil
        let hasArchive = settings[ContractArchive.key] != nil
        var ledger = try ContractSettlement.decode(settings[ContractSettlement.key].map(unwrap))
        var archive = try ContractArchive.decode(settings[ContractArchive.key].map(unwrap))
        guard ledger.isEmpty, archive.sources.isEmpty, archive.approvals.isEmpty else { throw BackupError.notBackup }
        for (i,part) in parts.enumerated() {
            let data = try part.readData(in: folder, index: i)
            switch part.kind {
            case "setting" where part.key != ContractArchive.key && part.key != ContractSettlement.key && settings[part.key] == nil:
                settings[part.key] = data
            case "settlement" where hasSettlements && ledger[part.key] == nil:
                ledger[part.key] = try decoder.decode(ContractSettlement.self,from:data)
            case "history" where hasArchive && archive.approvals[part.key] == nil:
                archive.approvals[part.key] = try decoder.decode([ContractSettlement].self,from:data)
            case "payroll" where hasArchive && archive.sources[part.key] == nil:
                archive.sources[part.key] = try decoder.decode([ContractArchive.Row].self,from:data)
            default: throw BackupError.notBackup
            }
        }
        if hasSettlements { settings[ContractSettlement.key] = try wrap(ledger) }
        if hasArchive { settings[ContractArchive.key] = try wrap(archive) }
        return settings
    }
}
