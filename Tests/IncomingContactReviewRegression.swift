// swiftc -parse-as-library Tests/IncomingContactReviewRegression.swift YAAM/IncomingContactReview.swift YAAM/QRZIncomingRecoveryArchive.swift YAAM/QSOIdentity.swift -o /tmp/yaam-incoming-review && /tmp/yaam-incoming-review
import Foundation

@main
struct IncomingContactReviewRegression {
    static func main() throws {
        let activity = IncomingActivitySearch.windows(records: [
            ["CALL": "K1ABC", "QSO_DATE": "20260802", "TIME_ON": "1200", "BAND": "20M"],
            ["CALL": "W1AW", "QSO_DATE": "20260802", "TIME_ON": "120430", "BAND": "20M"],
            ["CALL": "K2ABC", "QSO_DATE": "20260802", "TIME_ON": "1211", "BAND": "20M"],
            ["CALL": "W1AW", "QSO_DATE": "20260803", "TIME_ON": "1200", "BAND": "40M"],
            ["CALL": "K3ABC", "QSO_DATE": "20260802", "TIME_ON": "2500", "BAND": "40M"],
            ["CALL": "K4ABC", "QSO_DATE": "20260802", "TIME_ON": "1800", "BAND": "40M"]
        ], date: "2026-08-02", callsign: "w1aw")
        precondition(activity.count == 3 && activity[0].band == "20M")
        precondition(activity[0].start == "120000" && activity[0].end == "120430"
                     && activity[0].count == 2 && activity[0].matchingCallCount == 1)
        precondition(IncomingActivitySearch.windows(records: [], date: "2026-02-30", callsign: "W1AW").isEmpty)
        var review = IncomingContactReview()
        precondition(review.time.isEmpty && review.band.isEmpty && review.mode.isEmpty)
        precondition(review.problem != nil)
        precondition(IncomingContactReview.requestedTimeHint(requestedAt: "2026-12-17 17:08:37", qsoDate: "2026-12-17") == "170837")
        precondition(IncomingContactReview.requestedTimeHint(requestedAt: "20261217T170837", qsoDate: "20261217") == "170837")
        precondition(IncomingContactReview.requestedTimeHint(requestedAt: "2026-12-17 24:08:37", qsoDate: "2026-12-17") == nil)
        precondition(IncomingContactReview.requestedTimeHint(requestedAt: "2026-02-29 17:08:37", qsoDate: "2026-02-29") == nil,
                     "An invalid calendar date must not activate the time probe")
        precondition(IncomingContactReview.requestedTimeHint(requestedAt: "2024-02-29 17:08:37", qsoDate: "20240229") == "170837",
                     "A valid leap day remains eligible")
        precondition(IncomingContactReview.requestedTimeHint(requestedAt: "2026-12-18 17:08:37", qsoDate: "2026-12-17") == nil,
                     "A different Request Received date must not become a QSO-time hint")
        precondition(IncomingContactReview.isValidQSODate("2026-12-17"))
        precondition(IncomingContactReview.isValidQSODate("20240229"))
        precondition(!IncomingContactReview.isValidQSODate("2026-02-29"))
        precondition(!IncomingContactReview.isValidQSODate("2026-12-17 junk"))
        precondition(IncomingContactReview.receiptProbeBands.first == "160M" && IncomingContactReview.receiptProbeBands.last == "6M")
        var probeRecords = IncomingContactReview.receiptProbeBands.map { band in
            ["CALL": "W1AW", "QSO_DATE": "20261217", "TIME_ON": "170837", "BAND": band]
        }
        probeRecords.append(contentsOf: [
            ["CALL": "W1AW", "QSO_DATE": "20261217", "TIME_ON": "170837", "BAND": "2M"],
            ["CALL": "K1ABC", "QSO_DATE": "20261217", "TIME_ON": "170837", "BAND": "20M"],
            ["CALL": "W1AW", "QSO_DATE": "20261218", "TIME_ON": "170837", "BAND": "20M"],
            ["CALL": "W1AW", "QSO_DATE": "20261217", "TIME_ON": "170838", "BAND": "20M"],
            ["CALL": "W1AW", "QSO_DATE": "20261217", "TIME_ON": "", "TIME_OFF": "170837", "FREQ": "7.030"]
        ])
        let probe = IncomingContactReview.receiptTimeMatchIndexes(
            requestedAt: "2026-12-17 17:08:37", qsoDate: "2026-12-17", callsign: "W1AW", records: probeRecords
        )
        precondition(probe?.time == "170837" && probe?.indexes == Array(0...10) + [14, 15],
                     "Search must match date and hour/minute across every 160M–6M band, ignore seconds, and reject other bands, dates, and calls")
        precondition(IncomingContactReview.receiptTimeMatchIndexes(
            requestedAt: "2026-12-18 17:08:37", qsoDate: "2026-12-17", callsign: "W1AW", records: probeRecords
        ) == nil, "Different request dates must not activate the band check")
        var qrZRecords = IncomingContactReview.receiptProbeBands.map { band in
            ["CALL": "W1AW", "QSO_DATE": "20261217", "TIME_ON": "170837", "BAND": band,
             "QRZLOG_QSL_RCVD": band == "6M" ? "Y" : "N", "MODE": "FT8"]
        }
        qrZRecords.append(["CALL": "W1AW", "QSO_DATE": "20261217", "TIME_ON": "170838", "BAND": "20M", "QRZLOG_QSL_RCVD": "Y"])
        let qrZMatches = IncomingContactReview.matchingQRZReceiptRecords(qrZRecords, callsign: "w1aw", qsoDate: "2026-12-17", time: "17:08:37")
        precondition(qrZMatches.count == 12 && qrZMatches.first(where: { $0.band == "6M" })?.confirmed == true,
                     "The remote read-only result must match by date and hour/minute, preserve seconds and confirmation state")
        precondition(qrZMatches.first(where: { $0.time == "170838" })?.band == "20M")
        precondition(qrZMatches.filter(\.confirmed).count == 2)
        let sameDayQRZCandidates = IncomingContactReview.sameDayQRZReceiptRecords(
            qrZRecords, callsign: "w1aw", qsoDate: "2026-12-17"
        )
        precondition(sameDayQRZCandidates.count == 12 && sameDayQRZCandidates.first?.time == "170837",
                     "Same-day QRZ records at other times should be surfaced as diagnostic clues")
        precondition(sameDayQRZCandidates.allSatisfy { IncomingContactReview.receiptProbeBands.contains($0.band) },
                     "Same-day diagnostic candidates must stay within 160M–6M")
        precondition(IncomingContactReview.sameDayQRZReceiptRecords(
            qrZRecords, callsign: "W1AW", qsoDate: "2026-12-18"
        ).isEmpty, "Same-day diagnostics must not cross QSO dates")

        let localRequests = [
            QRZIncomingConfirmation(callsign: "W1AW", qsoDate: "2026-12-17", requestedAt: "2026-12-17 17:08:37", rawSummary: "", qsoID: "linked-1"),
            QRZIncomingConfirmation(callsign: "K1ABC", qsoDate: "2026-12-17", requestedAt: "2026-12-17 17:08:37", rawSummary: "", qsoID: "unlinked-2"),
            QRZIncomingConfirmation(callsign: "N0CALL", qsoDate: "", requestedAt: "", rawSummary: "", qsoID: "no-date")
        ]
        var localRecords = [
            ["CALL": "W1AW", "QSO_DATE": "20261217", "STATION_CALLSIGN": "W1AW", "APP_YAAM_INCOMING_REQUEST": "linked-1"],
            ["CALL": "K1ABC", "QSO_DATE": "20261217", "STATION_CALLSIGN": "W1AW"],
            ["CALL": "N0CALL", "QSO_DATE": "20261217", "STATION_CALLSIGN": "OTHER"]
        ]
        localRecords.append(["CALL": "W1AW", "QSO_DATE": "20261217", "STATION_CALLSIGN": "OTHER", "APP_YAAM_INCOMING_REQUEST": "unlinked-2"])
        let localState = IncomingContactReview.localRequestState(
            requests: localRequests, records: localRecords, stationCallsign: "W1AW"
        )
        precondition(localState.needsReviewIDs == [localRequests[1].id, localRequests[2].id],
                     "Only a uniquely linked QSO belonging to the active station clears review")
        precondition(localState.candidateIDs == [localRequests[0].id, localRequests[1].id, localRequests[2].id],
                     "Call/date candidates retain the existing behavior, including requests without a QSO date")
        precondition(IncomingContactReview.uniqueConfirmedQRZReceiptMatch(qrZMatches) == nil,
                     "Multiple QRZ candidates must never trigger automatic recovery, even when confirmed")
        precondition(IncomingContactReview.uniqueConfirmedQRZReceiptMatch([]) == nil,
                     "A local match cannot trigger automatic recovery when QRZ returned no record")
        let uniqueConfirmedQRZMatch = qrZMatches.first { $0.band == "6M" }!
        precondition(IncomingContactReview.uniqueConfirmedQRZReceiptMatch([uniqueConfirmedQRZMatch]) == uniqueConfirmedQRZMatch,
                     "Only one confirmed QRZ record is eligible for automatic recovery")
        let pendingQRZRecords = qrZRecords.map { record -> [String: String] in
            var pending = record
            pending["QRZLOG_QSL_RCVD"] = "N"
            pending["APP_QRZLOG_STATUS"] = "UPLOADED"
            return pending
        }
        let pendingQRZMatches = IncomingContactReview.matchingQRZReceiptRecords(
            pendingQRZRecords, callsign: "W1AW", qsoDate: "20261217", time: "170837"
        )
        precondition(pendingQRZMatches.count == 12 && pendingQRZMatches.allSatisfy { !$0.confirmed },
                     "An existing but unconfirmed QRZ record must never produce a congratulations result")
        precondition(IncomingContactReview.uniqueConfirmedQRZReceiptMatch(pendingQRZMatches) == nil,
                     "An unconfirmed QRZ record must never trigger automatic recovery")
        precondition(IncomingContactReview.matchingQRZReceiptRecords(
            qrZRecords, callsign: "W1AW", qsoDate: "20261217", time: "170939"
        ).isEmpty, "A different minute must not be described as a QRZ match")
        precondition(IncomingContactReview.sameReceiptQSOByMinute(
            ["CALL": "W1AW", "QSO_DATE": "20261217", "TIME_ON": "170837", "BAND": "20M", "MODE": "FT8"],
            ["CALL": "W1AW", "QSO_DATE": "20261217", "TIME_ON": "170839", "BAND": "20M", "MODE": "FT8"]
        ), "A same-band and compatible-mode QSO in the same minute should prevent a duplicate QRZ upload")
        review.call = "w1aw"; review.station = "EP2AES"; review.date = "20261020"
        review.time = "1435"; review.band = "20m"; review.mode = "FT8"; review.evidence = "Operator reply checked against notebook"
        precondition(review.problem != nil, "No upload readiness before explicit verification")
        review.verified = true
        precondition(review.problem == nil)
        for time in ["", "240000", "126000", "125960", "120", "12:35", "１２３４"] {
            var bad = review; bad.time = time; precondition(bad.problem != nil, time)
        }
        for date in ["20260229", "20261301", "20260431", "", "2026-10-20"] {
            var bad = review; bad.date = date; precondition(bad.problem != nil, date)
        }
        var leap = review; leap.date = "20240229"; precondition(leap.problem == nil)
        var noBand = review; noBand.band = ""; precondition(noBand.problem != nil)
        var noMode = review; noMode.mode = ""; precondition(noMode.problem != nil)
        var noEvidence = review; noEvidence.evidence = "  "; precondition(noEvidence.problem != nil)
        var selfContact = review; selfContact.call = review.station; precondition(selfContact.problem != nil)
        var ft4 = review; ft4.mode = "FT4"
        precondition(ft4.fields["MODE"] == "MFSK" && ft4.fields["SUBMODE"] == "FT4")
        var fields = review.fields; fields["TIME_ON"] = "143500"
        precondition(QSOIdentity.exactKey(fields: fields) == QSOIdentity.exactKey(fields: review.fields))
        fields["MODE"] = "SSB"
        precondition(QSOIdentity.exactKey(fields: fields) != QSOIdentity.exactKey(fields: review.fields), "Call/date alone cannot prove a match")
        let roundtrip = try JSONDecoder().decode(IncomingContactReview.self, from: JSONEncoder().encode(review))
        precondition(roundtrip == review)
        var savedFields = review.fields
        savedFields["BAND"] = "20m"; savedFields["MODE"] = "ft8"; savedFields["TIME_ON"] = "143500"
        savedFields["APP_YAAM_INCOMING_EVIDENCE"] = review.evidence
        precondition(review.matchesSavedContact(savedFields), "Legacy spelling and equivalent timestamp precision must not prevent resuming a saved contact")
        var dirty = review; dirty.mode = "CW"; precondition(!dirty.matchesSavedContact(savedFields))
        dirty = review; dirty.time = "14:35"; precondition(!dirty.matchesSavedContact(savedFields))
        dirty = review; dirty.evidence = "Different reply"; precondition(!dirty.matchesSavedContact(savedFields))
        dirty = review; dirty.qrzAlreadyLogged = true; precondition(!dirty.matchesSavedContact(savedFields))
        var knownQRZ = review; knownQRZ.qrzAlreadyLogged = true
        precondition(knownQRZ.fields["APP_YAAM_QRZ_VERIFIED_PRESENT"] == "Y")
        precondition(knownQRZ.fields["QRZLOG_QSL_RCVD"] == nil)
        var legacyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(review)) as! [String: Any]
        legacyJSON.removeValue(forKey: "qrzAlreadyLogged")
        let legacyDraft = try JSONDecoder().decode(IncomingContactReview.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
        precondition(legacyDraft.qrzAlreadyLogged == nil && legacyDraft.fields["APP_YAAM_QRZ_VERIFIED_PRESENT"] == nil)
        precondition(review.fields.keys.allSatisfy { !$0.contains("QSL") && !$0.contains("UPLOAD") })
        precondition(IncomingRecoveryUploadOutcome.requiresFollowUp("Uploads finished with problems (Club Log): 1 uploaded"))
        precondition(IncomingRecoveryUploadOutcome.requiresFollowUp("Nothing uploaded: credential vault locked"))
        precondition(IncomingRecoveryUploadOutcome.requiresFollowUp("Uploads done: 3 uploaded; not checked: eQSL"))
        precondition(!IncomingRecoveryUploadOutcome.requiresFollowUp("Uploads done: 4 uploaded, 0 already there"))
        precondition(!IncomingRecoveryUploadOutcome.requiresFollowUp("No uploads are due"))
        print("Incoming contact review regression passed")
    }
}
