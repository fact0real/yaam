// Run from the repository root:
// swiftc -parse-as-library Tests/ImportRoundedDuplicateRegression.swift YAAM/ImportReview.swift \
//   YAAM/QSOIdentity.swift YAAM/SDRControlMergeEngine.swift YAAM/QSOMetadataFormatter.swift YAAM/OperatorModels.swift \
//   YAAM/AmateurBandSettings.swift YAAM/PortableActivity.swift YAAM/FrequencyBounds.swift YAAM/DXCCDatabase.swift \
//   YAAM/CountryFlagEngine.swift YAAM/CountryNameNormalizer.swift -o /tmp/yaam-rounded-import && /tmp/yaam-rounded-import

import Foundation

nonisolated struct QSORecordModel: Identifiable {
    var id = UUID()
    var index = 0
    var fields: [String: String] = [:]
    var isConfirmed = false
    subscript(key: String) -> String { fields[key] ?? "" }
}

nonisolated enum LogSourceFormat: String, Codable, Sendable {
    case adif
}

@main
struct ImportRoundedDuplicateRegression {
    static func main() {
        let existingID = UUID()
        let existing = [QSORecordModel(id: existingID, fields: [
            "CALL": "CX2SA", "QSO_DATE": "20261205", "TIME_ON": "0339",
            "BAND": "30m", "MODE": "FT8", "FREQ": "10.136", "GRIDSQUARE": "GF18"
        ])]
        let incoming: [String: String] = [
            "CALL": "CX2SA", "QSO_DATE": "20261205", "TIME_ON": "033945",
            "BAND": "30M", "MODE": "FT8", "FREQ": "10.13600", "GRIDSQUARE": "GF18AO", "NAME": "Jose Maria Gonzalez"
        ]

        let review = ImportReviewAnalyzer.analyze(
            sourceName: "wsjtx.adi", sourceURL: URL(fileURLWithPath: "/tmp/wsjtx.adi"),
            sourceFormat: .adif, destinationProfileID: nil,
            headers: Array(incoming.keys), incoming: [incoming], existing: existing
        )
        guard let item = review.items.first,
              item.kind == .confirmationUpdate,
              item.matchingRecordID == existingID,
              item.isSelected else {
            fatalError("A minute-rounded QSO and its second-precision copy must enrich the existing QSO automatically; got \(String(describing: review.items.first?.kind))")
        }

        let merged = ImportReviewAnalyzer.mergeUpdate(incoming: item.incomingFields, into: existing[0].fields)
        precondition(merged["NAME"] == "Jose Maria Gonzalez")
        precondition(merged["TIME_ON"] == "033945", "Import should retain the more precise UTC timestamp")
        precondition(merged["FREQ"] == "10.13600", "Import should retain the more precise frequency")

        let batch = ImportReviewAnalyzer.analyze(
            sourceName: "wsjtx.adi", sourceURL: URL(fileURLWithPath: "/tmp/wsjtx.adi"),
            sourceFormat: .adif, destinationProfileID: nil,
            headers: Array(incoming.keys), incoming: [existing[0].fields, incoming], existing: []
        )
        precondition(batch.items.count == 1 && batch.items[0].kind == .newQSO)
        precondition(batch.items[0].incomingFields["TIME_ON"] == "033945")
        precondition(batch.items[0].incomingFields["NAME"] == "Jose Maria Gonzalez")

        let engine = SDRControlMergeEngine.merge(
            localRecords: existing,
            incomingFields: [incoming],
            allowRoundedMinuteMatches: true
        )
        precondition(engine.records.count == 1 && engine.summary.updated == 1)
        precondition(engine.records[0].id == existingID && engine.records[0]["TIME_ON"] == "033945")

        var differentMinute = incoming
        differentMinute["TIME_ON"] = "034000"
        precondition(!QSOIdentity.isRoundedMinuteDuplicate(existing[0].fields, differentMinute))
        var secondPreciseContact = incoming
        secondPreciseContact["TIME_ON"] = "033955"
        precondition(!QSOIdentity.isRoundedMinuteDuplicate(incoming, secondPreciseContact))
        print("Rounded-time import duplicate regression passed.")
    }
}
