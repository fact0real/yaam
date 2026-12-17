//
//  ImportReview.swift
//  YAAM
//

import Foundation

nonisolated enum ImportReviewKind: String, CaseIterable, Sendable {
    case newQSO
    case confirmationUpdate
    case duplicate
    case potentialConflict
    case invalid

    var title: String {
        switch self {
        case .newQSO: return "New"
        case .confirmationUpdate: return "Confirmation update"
        case .duplicate: return "Duplicate"
        case .potentialConflict: return "Needs review"
        case .invalid: return "Invalid"
        }
    }

    var systemImage: String {
        switch self {
        case .newQSO: return "plus.circle.fill"
        case .confirmationUpdate: return "arrow.triangle.2.circlepath.circle.fill"
        case .duplicate: return "doc.on.doc"
        case .potentialConflict: return "exclamationmark.triangle.fill"
        case .invalid: return "xmark.octagon.fill"
        }
    }
}

nonisolated struct ImportReviewItem: Identifiable, Sendable {
    let id: UUID
    let kind: ImportReviewKind
    let incomingFields: [String: String]
    let matchingRecordID: UUID?
    let note: String
    var isSelected: Bool

    var callsign: String { incomingFields["CALL"] ?? "" }
    var date: String { incomingFields["QSO_DATE"] ?? "" }
    var time: String { incomingFields["TIME_ON"] ?? incomingFields["TIME_OFF"] ?? "" }
    var band: String { incomingFields["BAND"] ?? "" }
    var mode: String { incomingFields["MODE"] ?? "" }
}

nonisolated struct PendingImportReview: Identifiable, Sendable {
    let id: UUID
    let sourceName: String
    let sourceURL: URL
    let sourceFormat: LogSourceFormat
    let destinationProfileID: UUID?
    let headers: [String]
    var items: [ImportReviewItem]

    func count(for kind: ImportReviewKind) -> Int {
        items.filter { $0.kind == kind }.count
    }

    var selectedCount: Int { items.filter(\.isSelected).count }
}

nonisolated enum ImportReviewAnalyzer {
    private static let confirmationFields = Set([
        "LOTW_QSL_RCVD", "QRZLOG_QSL_RCVD", "QSL_RCVD", "EQSL_QSL_RCVD",
        "APP_YAAM_CLUBLOG_LOTW_STATE", "APP_YAAM_CONFIRMATION_STATUS", "APP_YAAM_NEW_CONFIRMED"
    ])

    /// The upload-status fields, each with its date field: the four of ADIF 3.1.7, YAAM's own Club Log field, and
    /// QRZCOM_QSO_DOWNLOAD_STATUS (the QSO is in the QRZ logbook). When a QSO already in the log comes in again, they
    /// only go up: an incoming Y replaces an empty or pending value (N, R, Q, I or M) and brings its date; a Y already
    /// there is never replaced. So whichever record wins a merge, a Y from either of them is kept.
    static let uploadStatusFields: [String: String] = [
        "LOTW_QSL_SENT": "LOTW_QSLSDATE",
        "EQSL_QSL_SENT": "EQSL_QSLSDATE",
        "QRZCOM_QSO_UPLOAD_STATUS": "QRZCOM_QSO_UPLOAD_DATE",
        "CLUBLOG_QSO_UPLOAD_STATUS": "CLUBLOG_QSO_UPLOAD_DATE",
        "APP_YAAM_CLUBLOG_SENT": "APP_YAAM_CLUBLOG_SENT_DATE",
        "QRZCOM_QSO_DOWNLOAD_STATUS": "QRZCOM_QSO_DOWNLOAD_DATE",
    ]

    private static let protectedEnrichmentFields = Set([
        "RANK_DXCC", "RANK_QSO", "RANK_BAND", "APP_YAAM_RANK_STATUS",
        "APP_YAAM_ENRICHED", "APP_YAAM_EMAIL_CHECKED", "APP_YAAM_RANK_CHECKED",
        "EMAIL", "QRZ_URL", "APP_YAAM_LAST_EMAIL", "APP_YAAM_EMAIL_SENT_DATE"
    ])

    static func analyze(
        sourceName: String,
        sourceURL: URL,
        sourceFormat: LogSourceFormat,
        destinationProfileID: UUID?,
        headers: [String],
        incoming: [[String: String]],
        existing: [QSORecordModel]
    ) -> PendingImportReview {
        // A file can contain the same contact more than once. Fold exact identity matches
        // before building review items so only one row can be added, while data supplied
        // by another copy can still fill fields missing from the first one.
        let incomingRecords = coalescedIncomingRecords(incoming)
        let exactLookup = Dictionary(grouping: existing, by: { normalizedUniqueKey($0.fields) })
        let baseLookup = Dictionary(grouping: existing, by: { QSOIdentity.baseKey(fields: $0.fields) })
        let relaxedLookup = Dictionary(grouping: existing, by: { relaxedKey($0.fields) })
        let callDateBandLookup = Dictionary(grouping: existing, by: { QSOIdentity.callDateBandKey(fields: $0.fields) })

        let items = incomingRecords.map { rawFields -> ImportReviewItem in
            let fields = normalizedFields(rawFields)
            let call = fields["CALL"] ?? ""
            let date = cleanDigits(fields["QSO_DATE"] ?? "")

            guard !call.isEmpty, date.count == 8 else {
                return ImportReviewItem(
                    id: UUID(),
                    kind: .invalid,
                    incomingFields: fields,
                    matchingRecordID: nil,
                    note: "CALL and an 8-digit QSO_DATE are required.",
                    isSelected: false
                )
            }

            let roundedMinuteMatch = callDateBandLookup[QSOIdentity.callDateBandKey(fields: fields)]?.first(where: {
                QSOIdentity.isRoundedMinuteDuplicate(fields, $0.fields)
            })
            let exactMatch = exactLookup[normalizedUniqueKey(fields)]?.first ??
                baseLookup[QSOIdentity.baseKey(fields: fields)]?.first(where: {
                    QSOIdentity.areModesCompatible(QSOIdentity.effectiveMode(fields), QSOIdentity.effectiveMode($0.fields))
                }) ?? roundedMinuteMatch

            if let match = exactMatch {
                let updates = meaningfulUpdates(incoming: fields, existing: match.fields)
                if updates.isEmpty {
                    return ImportReviewItem(
                        id: UUID(),
                        kind: .duplicate,
                        incomingFields: fields,
                        matchingRecordID: match.id,
                        note: "Already present in the active station log.",
                        isSelected: false
                    )
                }
                return ImportReviewItem(
                    id: UUID(),
                    kind: .confirmationUpdate,
                    incomingFields: fields,
                    matchingRecordID: match.id,
                    note: updates.sorted().joined(separator: ", "),
                    isSelected: true
                )
            }

            let relaxedCandidates = relaxedLookup[relaxedKey(fields)] ??
                (callDateBandLookup[QSOIdentity.callDateBandKey(fields: fields)]?.filter {
                    QSOIdentity.areModesCompatible(QSOIdentity.effectiveMode(fields), QSOIdentity.effectiveMode($0.fields))
                } ?? [])

            if let candidate = relaxedCandidates.min(by: {
                   timeDistance($0.fields, fields) < timeDistance($1.fields, fields)
               }),
               timeDistance(candidate.fields, fields) <= 300 {
                return ImportReviewItem(
                    id: UUID(),
                    kind: .potentialConflict,
                    incomingFields: fields,
                    matchingRecordID: candidate.id,
                    note: "A similar QSO exists within five minutes. Select it only if both contacts are valid.",
                    isSelected: false
                )
            }

            return ImportReviewItem(
                id: UUID(),
                kind: .newQSO,
                incomingFields: fields,
                matchingRecordID: nil,
                note: "Ready to add to the active station log.",
                isSelected: true
            )
        }

        return PendingImportReview(
            id: UUID(),
            sourceName: sourceName,
            sourceURL: sourceURL,
            sourceFormat: sourceFormat,
            destinationProfileID: destinationProfileID,
            headers: headers,
            items: items
        )
    }

    private static func coalescedIncomingRecords(_ records: [[String: String]]) -> [[String: String]] {
        var result: [[String: String]] = []
        for rawFields in records {
            let fields = normalizedFields(rawFields)
            let exactKey = normalizedUniqueKey(fields)
            let baseKey = QSOIdentity.baseKey(fields: fields)
            let matchIndex = result.firstIndex { candidate in
                if !exactKey.isEmpty && normalizedUniqueKey(candidate) == exactKey { return true }
                if QSOIdentity.isRoundedMinuteDuplicate(fields, candidate) { return true }
                guard !baseKey.isEmpty,
                      QSOIdentity.baseKey(fields: candidate) == baseKey else { return false }
                return QSOIdentity.areModesCompatible(
                    QSOIdentity.effectiveMode(fields),
                    QSOIdentity.effectiveMode(candidate)
                )
            }

            if let matchIndex {
                result[matchIndex] = mergeUpdate(incoming: fields, into: result[matchIndex])
            } else {
                result.append(fields)
            }
        }
        return result
    }

    static func mergeUpdate(incoming: [String: String], into existing: [String: String]) -> [String: String] {
        var merged = existing
        let incomingByKey = Dictionary(incoming.map { ($0.key.uppercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        for (key, value) in incoming {
            let cleanKey = key.uppercased()
            let cleanValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanValue.isEmpty else { continue }

            let existingValue = (merged[cleanKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if existingValue.isEmpty {
                merged[cleanKey] = cleanValue
            } else if cleanKey == "APP_QRZLOG_STATUS" {
                if qrzStatusRank(cleanValue) > qrzStatusRank(existingValue) {
                    merged[cleanKey] = cleanValue
                }
            } else if confirmationFields.contains(cleanKey) {
                // If existing is not affirmative and incoming is affirmative, update it.
                // If existing is already affirmative, never downgrade to non-affirmative.
                if isAffirmative(cleanValue) && !isAffirmative(existingValue) {
                    merged[cleanKey] = cleanValue
                }
            } else if protectedEnrichmentFields.contains(cleanKey) {
                if existingValue.isEmpty {
                    merged[cleanKey] = cleanValue
                }
            } else if let dateField = uploadStatusFields[cleanKey] {
                // Upload status only goes up: from empty or pending to uploaded, never back.
                if isUploaded(cleanValue) && !isUploaded(existingValue) {
                    merged[cleanKey] = cleanValue
                    let date = (incomingByKey[dateField] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !date.isEmpty { merged[dateField] = date }
                }
            }
        }
        if QSOIdentity.isRoundedMinuteDuplicate(incoming, existing) {
            if hasMorePreciseTime(incoming, than: existing) {
                for field in ["TIME_ON", "TIME_OFF"] {
                    if let value = incoming[field], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        merged[field] = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
            if frequencyDecimalPrecision(incoming["FREQ"] ?? "") > frequencyDecimalPrecision(existing["FREQ"] ?? ""),
               let frequency = incoming["FREQ"], !frequency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                merged["FREQ"] = frequency.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let comment = merged["COMMENT"] {
            let cleaned = QSOMetadataFormatter.cleanComment(comment)
            if cleaned.isEmpty {
                merged.removeValue(forKey: "COMMENT")
            } else {
                merged["COMMENT"] = cleaned
            }
        }
        return merged
    }

    private static func normalizedFields(_ fields: [String: String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: fields.map {
            ($0.key.uppercased(), $0.value.trimmingCharacters(in: .whitespacesAndNewlines))
        })
    }

    private static func meaningfulUpdates(incoming: [String: String], existing: [String: String]) -> [String] {
        var updates = incoming.compactMap { key, value -> String? in
            guard !value.isEmpty else { return nil }
            let oldValue = existing[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if oldValue.isEmpty { return key }
            if key == "APP_QRZLOG_STATUS" { return qrzStatusRank(value) > qrzStatusRank(oldValue) ? key : nil }
            if confirmationFields.contains(key), isAffirmative(value), !isAffirmative(oldValue) { return key }
            if uploadStatusFields[key] != nil, isUploaded(value), !isUploaded(oldValue) { return key }
            return nil
        }
        if QSOIdentity.isRoundedMinuteDuplicate(incoming, existing) {
            if hasMorePreciseTime(incoming, than: existing), !updates.contains("TIME_ON") {
                updates.append("TIME_ON")
            }
            if frequencyDecimalPrecision(incoming["FREQ"] ?? "") > frequencyDecimalPrecision(existing["FREQ"] ?? ""),
               !updates.contains("FREQ") {
                updates.append("FREQ")
            }
        }
        return updates
    }

    private static func hasMorePreciseTime(_ candidate: [String: String], than current: [String: String]) -> Bool {
        guard let candidateSeconds = QSOIdentity.secondsFromMidnight(candidate),
              let currentSeconds = QSOIdentity.secondsFromMidnight(current) else { return false }
        return candidateSeconds % 60 != 0 && currentSeconds % 60 == 0
    }

    private static func frequencyDecimalPrecision(_ rawValue: String) -> Int {
        let normalized = rawValue.replacingOccurrences(of: ",", with: ".")
        guard let decimal = normalized.firstIndex(of: ".") else { return 0 }
        return normalized[normalized.index(after: decimal)...].prefix(while: \.isNumber).count
    }

    /// QRZ's own status, APP_QRZLOG_STATUS: pending (NONE, N, QUEUED, ERROR or any other value) < UPLOADED < confirmed
    /// (C, CONFIRMED, and Y, V and VERIFIED, which AppState.isConfirmedValue also reads as a confirmation). When a QSO
    /// comes in again it only goes up.
    static func qrzStatusRank(_ value: String) -> Int {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "C", "CONFIRMED", "Y", "V", "VERIFIED": return 2
        case "UPLOADED": return 1
        default: return 0
        }
    }

    /// Uploaded and accepted: Y, and the values the QSL Hub also reads as sent (V, C, CONFIRMED).
    static func isUploaded(_ value: String) -> Bool {
        ["Y", "V", "C", "CONFIRMED"].contains(value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    private static func isAffirmative(_ value: String) -> Bool {
        ["Y", "V", "C", "YES", "TRUE", "1", "CONFIRMED", "RECEIVED"].contains(value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    private static func normalizedUniqueKey(_ fields: [String: String]) -> String {
        QSOIdentity.exactKey(fields: fields)
    }

    private static func relaxedKey(_ fields: [String: String]) -> String {
        QSOIdentity.relaxedKey(fields: fields)
    }

    private static func timeDistance(_ lhs: [String: String], _ rhs: [String: String]) -> Int {
        guard let lhsSeconds = seconds(lhs["TIME_ON"] ?? lhs["TIME_OFF"] ?? ""),
              let rhsSeconds = seconds(rhs["TIME_ON"] ?? rhs["TIME_OFF"] ?? "") else {
            return Int.max
        }
        return abs(lhsSeconds - rhsSeconds)
    }

    private static func seconds(_ raw: String) -> Int? {
        let clean = normalizedTime(raw)
        guard clean.count == 6 else { return nil }
        let hour = Int(clean.prefix(2)) ?? 0
        let minute = Int(clean.dropFirst(2).prefix(2)) ?? 0
        let second = Int(clean.dropFirst(4).prefix(2)) ?? 0
        guard hour < 24, minute < 60, second < 60 else { return nil }
        return hour * 3600 + minute * 60 + second
    }

    private static func normalizedTime(_ raw: String) -> String {
        let digits = cleanDigits(raw)
        if digits.count == 4 { return digits + "00" }
        return String(digits.prefix(6))
    }

    private static func cleanDigits(_ raw: String) -> String {
        String(raw.filter(\.isNumber))
    }
}
