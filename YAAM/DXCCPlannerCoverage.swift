import Foundation

nonisolated struct DXCCPlannerEntity: Identifiable, Sendable {
    let code: Int
    let name: String
    let continent: String
    let flagEmoji: String
    let isIsland: Bool
    let qsoCountsByBand: [String: Int]
    let confirmedBands: Set<String>

    var id: Int { code }

    var totalQSOCount: Int {
        qsoCountsByBand.values.reduce(0, +)
    }

    func qsoCount(on band: String?) -> Int {
        guard let band else { return totalQSOCount }
        return qsoCountsByBand[band, default: 0]
    }

    func isWorked(on band: String?) -> Bool {
        qsoCount(on: band) > 0
    }
}

nonisolated enum DXCCPlannerCoverageBuilder {
    static func make(records: [QSORecordModel]) -> [DXCCPlannerEntity] {
        var metadataByCode: [Int: DXCCEntityInfo] = [:]
        for info in DXCCDatabase.allEntities {
            guard let entity = DXCCEntityCatalog.entity(named: info.entityName),
                  !entity.isDeleted else { continue }
            metadataByCode[entity.code] = info
        }

        var qsoCounts: [Int: [String: Int]] = [:]
        var confirmedBands: [Int: Set<String>] = [:]
        for record in records {
            guard !Task.isCancelled else { return [] }
            let resolution = LogDXCCEntity.resolve(record.fields)
            guard let entity = resolution.entity, !entity.isDeleted else { continue }

            let band = ConfirmationOpportunityIndex.normalizedBand(for: record)
            qsoCounts[entity.code, default: [:]][band, default: 0] += 1
            if record.isConfirmed {
                confirmedBands[entity.code, default: []].insert(band)
            }
        }

        return DXCCEntityCatalog.byCode.values
            .filter { !$0.isDeleted }
            .map { entity in
                let metadata = metadataByCode[entity.code]
                return DXCCPlannerEntity(
                    code: entity.code,
                    name: metadata?.entityName ?? entity.name,
                    continent: metadata?.continent ?? "??",
                    flagEmoji: metadata?.flagEmoji ?? countryToFlag(entity.name),
                    isIsland: DXCCIslandCatalog.codes.contains(entity.code),
                    qsoCountsByBand: qsoCounts[entity.code, default: [:]],
                    confirmedBands: confirmedBands[entity.code, default: []]
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
