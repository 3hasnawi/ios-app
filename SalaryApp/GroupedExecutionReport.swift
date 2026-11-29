import Foundation

nonisolated struct GroupedExecutionSection: Identifiable, Sendable {
    let entity: TransferEntity
    let rows: [ReportRow]
    let detailTotal: Double
    let matches: Bool
    var id: String { entity.id }

    init(entity: TransferEntity, rows: [ReportRow]) {
        self.entity = entity
        self.rows = rows
        detailTotal = rows.reduce(0) { $0 + $1.amount }
        matches = entity.missingAmounts == 0 && !rows.isEmpty && detailTotal == entity.group.total &&
            rows.allSatisfy { $0.entity == entity.group.title && !$0.name.isEmpty && $0.amount.isFinite && $0.amount >= 0 && $0.amount.rounded() == $0.amount }
    }
}

nonisolated struct GroupedExecutionBook: Sendable {
    let current: [GroupedExecutionSection]
    let deferred: [GroupedExecutionSection]?

    init(batch: ContractTransferBatch) {
        func sections(_ phase: ContractTransferPhase) -> [GroupedExecutionSection] {
            batch.parts.compactMap { part in
                guard part.entity.payrollRecipient == nil, let entity = part.portion(phase) else { return nil }
                return GroupedExecutionSection(entity: entity, rows: part.rows(phase))
            }
        }
        current = sections(.current)
        deferred = sections(.deferred)
    }

    init(entities: [TransferEntity], rows: [String: [ReportRow]]) {
        current = entities.filter { $0.payrollRecipient == nil }.map {
            GroupedExecutionSection(entity: $0, rows: rows[$0.group.title] ?? [])
        }
        deferred = nil
    }

    func sections(_ category: TransferCategory, phase: ContractTransferPhase) -> [GroupedExecutionSection] {
        (phase == .current ? current : deferred ?? []).filter { $0.entity.category == category }
    }
}
