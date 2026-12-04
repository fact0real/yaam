import Foundation

nonisolated struct QSORecordModel {
    var id = UUID()
    var fields: [String: String]
    var isConfirmed = false
    subscript(_ key: String) -> String { fields[key] ?? "" }
}

@main struct RussianEntityGroupingRegression {
    static func main() {
        let completeDXCCCoverage = ConfirmationOpportunityIndex(records: [])
        precondition(completeDXCCCoverage.countryBandCoverage.count == 340, "Default coverage must include every active DXCC entity")

        func country(_ name: String, _ dxcc: String, call: String = "UA9ABC") -> String {
            ConfirmationOpportunityIndex.normalizedCountry(for: QSORecordModel(fields: ["COUNTRY": name, "DXCC": dxcc, "CALL": call]))
        }
        let defaults = UserDefaults.standard
        let bandsKey = AmateurBandSettings.userDefaultsKey
        let autoIncludeKey = AmateurBandSettings.autoIncludeKey
        let previousBands = defaults.object(forKey: bandsKey)
        let previousAutoInclude = defaults.object(forKey: autoIncludeKey)
        defaults.set(["2m"], forKey: bandsKey)
        defaults.set(false, forKey: autoIncludeKey)
        let fixedCoreBands = ConfirmationOpportunityIndex(records: [
            QSORecordModel(fields: ["COUNTRY": "Germany", "DXCC": "230", "BAND": "20m"])
        ], allKnownEntities: [])
        let germany = fixedCoreBands.countryBandCoverage[0]
        precondition(AmateurBandSettings.coreBands.allSatisfy { band in germany.bands.contains { $0.band == band } })
        precondition(germany.bands.first { $0.band == "20m" }?.state == .worked, "A core band stays visible when disabled in settings")
        if let previousBands { defaults.set(previousBands, forKey: bandsKey) } else { defaults.removeObject(forKey: bandsKey) }
        if let previousAutoInclude { defaults.set(previousAutoInclude, forKey: autoIncludeKey) } else { defaults.removeObject(forKey: autoIncludeKey) }

        precondition(country("Russia", "15") == "Asiatic Russia")
        precondition(country("Russia", "54") == "European Russia")
        precondition(country("Russian Federation", "54", call: "UA9ABC/EA") == "European Russia", "Explicit entity wins over portable prefix")
        precondition(country("", "15", call: "K1ABC") == "Asiatic Russia")
        precondition(country("European Russia", "15") == "Asiatic Russia", "Recorded DXCC identity is used; original conflicting fields remain available for review")
        precondition(country("Russia", "126") == "Kaliningrad", "A distinct recorded Russian entity must not be collapsed into mainland Russia")
        precondition(country("Russia", "garbage").isEmpty)
        precondition(country("Russia", "", call: "UA9ABC/EA").isEmpty, "A foreign portable prefix conflicting with Russia needs review")
        precondition(country("Russia", "", call: "K1ABC").isEmpty)
        precondition(country("Russia", "", call: "UA9ABC") == "Asiatic Russia")
        precondition(country("Russia", "", call: "UA3ABC") == "European Russia")
        let fields = ["COUNTRY": "Russia", "DXCC": "15", "CALL": "UA9ABC", "BAND": "20m", "COMMENT": "Original imported value"]
        let record = QSORecordModel(fields: fields)
        let european = QSORecordModel(fields: ["COUNTRY": "Russia", "DXCC": "54", "CALL": "UA3ABC", "BAND": "20m"])
        let index = ConfirmationOpportunityIndex(records: [record, european], allKnownEntities: [])
        precondition(index.countryBandCoverage.filter { $0.totalQSOs > 0 }.map(\.country).sorted() == ["Asiatic Russia", "European Russia"])
        precondition(ConfirmationOpportunityIndex.matchesCountryFilter(for: record, selectedCountries: ["Asiatic Russia"]))
        precondition(!ConfirmationOpportunityIndex.matchesCountryFilter(for: record, selectedCountries: ["European Russia"]))
        precondition(record.fields == fields, "Grouping must never rewrite historical ADIF")
        let exported = generateADIF(originalContent: "", records: [record.fields, european.fields])
        let imported = parseADIF(content: exported).records.map { QSORecordModel(fields: $0) }
        let roundTrip = ConfirmationOpportunityIndex(records: imported, allKnownEntities: [])
        precondition(imported.map(\.fields) == [record.fields, european.fields])
        precondition(roundTrip.countryBandCoverage.reduce(0) { $0 + $1.totalQSOs } == 2)
        precondition(roundTrip.countryBandCoverage.filter { $0.totalQSOs > 0 }.map(\.country).sorted() == ["Asiatic Russia", "European Russia"])

        print("PASS Russian ADIF entity grouping, distinct continents, portable ambiguity, filtering and original-field preservation")
    }
}
