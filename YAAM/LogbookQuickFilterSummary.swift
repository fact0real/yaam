import Foundation

nonisolated struct LogbookQuickFilterSummaryInput: Sendable {
    let records: [QSORecordModel]
    let confirmationOpportunityIndex: ConfirmationOpportunityIndex?
    let newlyConfirmedRecordIDs: Set<UUID>
    let emailedCallsigns: Set<String>
    let qslEmailCallsigns: Set<String>
    let todayLocal: String
    let todayUTC: String
    let newConfirmationCutoff: String
    let newConfirmationFutureLimit: String
}

nonisolated struct LogbookQuickFilterSummary: Sendable {
    let todayConfirmedCount: Int
    let todayConfirmedUnsentCount: Int
    let todayConfirmedReadyUnsentCount: Int
    let newlyConfirmedRecordIDs: Set<UUID>
    let emailedCallsigns: Set<String>
    let emailedQSOCount: Int
    let uniqueEmailCount: Int
    let newBandCount: Int
    let overduePendingCount: Int
    let unconfirmedCount: Int
    let lotwWaitingCount: Int
    let todayConfirmedRecords: [QSORecordModel]
    let todayConfirmedRecordIDs: Set<UUID>
    let confirmationOpportunityIndex: ConfirmationOpportunityIndex

    static let empty = LogbookQuickFilterSummary(
        todayConfirmedCount: 0,
        todayConfirmedUnsentCount: 0,
        todayConfirmedReadyUnsentCount: 0,
        newlyConfirmedRecordIDs: [],
        emailedCallsigns: [],
        emailedQSOCount: 0,
        uniqueEmailCount: 0,
        newBandCount: 0,
        overduePendingCount: 0,
        unconfirmedCount: 0,
        lotwWaitingCount: 0,
        todayConfirmedRecords: [],
        todayConfirmedRecordIDs: [],
        confirmationOpportunityIndex: ConfirmationOpportunityIndex(records: [])
    )

    static func make(input: LogbookQuickFilterSummaryInput) -> Self {
        let index = input.confirmationOpportunityIndex ?? ConfirmationOpportunityIndex(records: input.records)
        let dateFields = [
            "APP_QRZLOG_QSLDATE", "QRZLOG_QSLRDATE", "APP_QRZLOG_QSLRDATE",
            "LOTW_QSLRDATE", "APP_LOTW_QSLRDATE", "EQSL_QSLRDATE",
            "APP_EQSL_QSLRDATE", "QSLRDATE"
        ]
        var newlyConfirmedIDs = input.newlyConfirmedRecordIDs
        var todayRecords: [QSORecordModel] = []
        var todayUnsent = 0
        var todayReadyUnsent = 0
        var emailedCount = 0
        var emailCallsigns = Set<String>()
        var newBandCount = 0
        var overduePendingCount = 0
        var unconfirmedCount = 0
        var lotwWaitingCount = 0

        for record in input.records {
            let callsign = record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if input.emailedCallsigns.contains(callsign) { emailedCount += 1 }
            let email = record["EMAIL"].trimmingCharacters(in: .whitespacesAndNewlines)
            if !callsign.isEmpty && email.contains("@") && email.contains(".") {
                emailCallsigns.insert(callsign)
            }

            if !record.isConfirmed {
                unconfirmedCount += 1
                if let age = record.qsoAgeInDays, age >= 30 { overduePendingCount += 1 }
            }
            if !record.isLotwConfirmed && record.isLotwSent { lotwWaitingCount += 1 }
            if index.opportunity(for: record.id)?.addsCountryBandCredit == true { newBandCount += 1 }

            if !newlyConfirmedIDs.contains(record.id) {
                if record["APP_YAAM_NEW_CONFIRMED"] == "Y" {
                    newlyConfirmedIDs.insert(record.id)
                } else {
                    for field in dateFields {
                        guard let rawDate = record.fields[field]?.trimmingCharacters(in: .whitespacesAndNewlines),
                              rawDate.count >= 8 else { continue }
                        let date = String(rawDate.prefix(8))
                        if date >= input.newConfirmationCutoff && date <= input.newConfirmationFutureLimit {
                            newlyConfirmedIDs.insert(record.id)
                            break
                        }
                    }
                }
            }

            guard record.isConfirmed else { continue }
            let qsoDate = record["QSO_DATE"].trimmingCharacters(in: .whitespacesAndNewlines)
            var isToday = qsoDate == input.todayLocal || qsoDate == input.todayUTC
            if !isToday {
                for field in dateFields {
                    guard let rawDate = record.fields[field]?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
                    let date = String(rawDate.prefix(8))
                    if date == input.todayLocal || date == input.todayUTC {
                        isToday = true
                        break
                    }
                }
            }
            guard isToday else { continue }
            todayRecords.append(record)

            let sentByRecord = record["QSL_SENT"].uppercased() == "Y"
                || !(record.fields["APP_YAAM_EMAIL_SENT_DATE"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                || (!callsign.isEmpty && input.qslEmailCallsigns.contains(callsign))
            if !sentByRecord {
                todayUnsent += 1
                if !record["EMAIL"].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    todayReadyUnsent += 1
                }
            }
        }

        todayRecords.sort {
            ($0["TIME_ON"], $0["QSO_DATE"]) > ($1["TIME_ON"], $1["QSO_DATE"])
        }

        return Self(
            todayConfirmedCount: todayRecords.count,
            todayConfirmedUnsentCount: todayUnsent,
            todayConfirmedReadyUnsentCount: todayReadyUnsent,
            newlyConfirmedRecordIDs: newlyConfirmedIDs,
            emailedCallsigns: input.emailedCallsigns,
            emailedQSOCount: emailedCount,
            uniqueEmailCount: emailCallsigns.count,
            newBandCount: newBandCount,
            overduePendingCount: overduePendingCount,
            unconfirmedCount: unconfirmedCount,
            lotwWaitingCount: lotwWaitingCount,
            todayConfirmedRecords: todayRecords,
            todayConfirmedRecordIDs: Set(todayRecords.map(\.id)),
            confirmationOpportunityIndex: index
        )
    }
}
