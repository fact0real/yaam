import Foundation

/// Incoming supplies a request, not verified QSO data. No time, band or mode defaults.
nonisolated struct IncomingContactReview: Codable, Equatable, Sendable {
    var call = ""
    var date = ""
    var time = ""
    var band = ""
    var mode = ""
    var station = ""
    var evidence = ""
    var verified = false
    var separateContact = false
    var qrzAlreadyLogged: Bool? = nil
    init() {}

    static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    struct LocalRequestState: Equatable {
        var needsReviewIDs: Set<String>
        var candidateIDs: Set<String>
    }

    /// Computes the Incoming panel's local summaries with one pass over the station log.
    /// This view can contain dozens of requests and the station log can contain tens of thousands of QSOs.
    static func localRequestState(
        requests: [QRZIncomingConfirmation],
        records: [[String: String]],
        stationCallsign: String
    ) -> LocalRequestState {
        let station = clean(stationCallsign)
        let validStation = !station.isEmpty && station != "DEFAULT"
        let requestCalls = Set(requests.map { clean($0.callsign) }.filter { !$0.isEmpty })
        let requestCallDates = Set(requests.compactMap { request -> String? in
            let call = clean(request.callsign)
            let date = QSOIdentity.normalizedDate(request.qsoDate)
            guard !call.isEmpty, !date.isEmpty else { return nil }
            return "\(call)|\(date)"
        })
        let requestedRecoveryKeys = Set(requests.map(\.recoveryKey))
        var callsWithRecords = Set<String>()
        var callDatesWithRecords = Set<String>()
        var linkedRecordCounts: [String: Int] = [:]

        for fields in records {
            let call = clean(fields["CALL"] ?? "")
            guard !call.isEmpty, requestCalls.contains(call) else { continue }
            callsWithRecords.insert(call)
            let date = QSOIdentity.normalizedDate(fields["QSO_DATE"] ?? "")
            if !date.isEmpty {
                let key = "\(call)|\(date)"
                if requestCallDates.contains(key) { callDatesWithRecords.insert(key) }
            }

            guard validStation else { continue }
            let stationFields = fields.filter { $0.key.uppercased() == "STATION_CALLSIGN" }.values
            guard stationFields.allSatisfy({
                let recordStation = clean($0)
                return recordStation.isEmpty || recordStation == station
            }) else { continue }
            for key in QRZIncomingRecoveryArchive.linkedKeys(fields) where requestedRecoveryKeys.contains(key) {
                linkedRecordCounts[key, default: 0] += 1
            }
        }

        var needsReviewIDs = Set<String>()
        var candidateIDs = Set<String>()
        for request in requests {
            if linkedRecordCounts[request.recoveryKey] != 1 { needsReviewIDs.insert(request.id) }
            let call = clean(request.callsign)
            let date = QSOIdentity.normalizedDate(request.qsoDate)
            let hasCandidate = date.isEmpty
                ? callsWithRecords.contains(call)
                : callDatesWithRecords.contains("\(call)|\(date)")
            if hasCandidate { candidateIDs.insert(request.id) }
        }
        return LocalRequestState(needsReviewIDs: needsReviewIDs, candidateIDs: candidateIDs)
    }

    static func isValidQSODate(_ value: String) -> Bool {
        let date = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard date.range(of: #"^(?:[0-9]{8}|[0-9]{4}-[0-9]{2}-[0-9]{2})$"#, options: .regularExpression) != nil else { return false }
        return validGregorianDate(date.filter(\.isNumber))
    }

    /// Request Received is only a speculative clock-time hint. Use its hour and minute for a
    /// search only when its calendar date is exactly the reported QSO date.
    static func requestedTimeHint(requestedAt: String, qsoDate: String) -> String? {
        let request = requestedAt.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanQSODate = qsoDate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanQSODate.range(of: #"^(?:[0-9]{8}|[0-9]{4}-[0-9]{2}-[0-9]{2})$"#, options: .regularExpression) != nil else { return nil }
        let dateDigits = cleanQSODate.filter(\.isNumber)
        guard dateDigits.count == 8,
              validGregorianDate(dateDigits),
              let match = request.range(of: #"^([0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{8})[ T]+([0-9]{2}):?([0-9]{2}):?([0-9]{2})$"#, options: .regularExpression) else { return nil }
        let fields = String(request[match]).split(whereSeparator: { $0 == " " || $0 == "T" })
        guard fields.count == 2 else { return nil }
        let requestDate = fields[0].filter(\.isNumber)
        guard requestDate == dateDigits else { return nil }
        let clock = fields[1].filter(\.isNumber)
        guard clock.count == 6,
              let hour = Int(clock.prefix(2)), hour < 24,
              let minute = Int(clock.dropFirst(2).prefix(2)), minute < 60,
              let second = Int(clock.suffix(2)), second < 60 else { return nil }
        return clock
    }

    private static func validGregorianDate(_ digits: String) -> Bool {
        guard digits.count == 8,
              let year = Int(digits.prefix(4)),
              let month = Int(digits.dropFirst(4).prefix(2)),
              let day = Int(digits.suffix(2)) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return false }
        let normalized = calendar.dateComponents([.year, .month, .day], from: date)
        return normalized.year == year && normalized.month == month && normalized.day == day
    }

    static let receiptProbeBands: [String] = ["160M", "80M", "60M", "40M", "30M", "20M", "17M", "15M", "12M", "10M", "6M"]

    static func matchingQRZReceiptRecords(
        _ records: [[String: String]],
        callsign: String,
        qsoDate: String,
        time: String
    ) -> [QRZIncomingReceiptBandMatch] {
        let call = clean(callsign)
        let date = QSOIdentity.normalizedDate(qsoDate)
        let targetTime = QSOIdentity.normalizedTime(time)
        let bands = Set(receiptProbeBands)
        return records.compactMap { record in
            let recordTime = record["TIME_ON"]?.isEmpty == false ? record["TIME_ON"]! : (record["TIME_OFF"] ?? "")
            let normalizedRecordTime = QSOIdentity.normalizedTime(recordTime)
            let band = QSOIdentity.resolvedBand(record)
            guard QSOIdentity.clean(record["CALL"] ?? "") == call,
                  QSOIdentity.normalizedDate(record["QSO_DATE"] ?? "") == date,
                  normalizedRecordTime.count == 6,
                  targetTime.count == 6,
                  normalizedRecordTime.prefix(4) == targetTime.prefix(4),
                  bands.contains(band) else { return nil }
            let qslReceived = QSOIdentity.clean(record["QRZLOG_QSL_RCVD"] ?? "")
            let status = QSOIdentity.clean(record["APP_QRZLOG_STATUS"] ?? "")
            let confirmed = qslReceived == "Y" || ["C", "CONFIRMED"].contains(status)
            return QRZIncomingReceiptBandMatch(
                band: band,
                mode: QSOIdentity.effectiveMode(record),
                time: normalizedRecordTime,
                fields: record,
                confirmed: confirmed
            )
        }
    }

    /// Same-call, same-date records are diagnostic clues only. They do not qualify
    /// for automatic recovery unless they also match the requested hour/minute.
    static func sameDayQRZReceiptRecords(
        _ records: [[String: String]],
        callsign: String,
        qsoDate: String
    ) -> [QRZIncomingReceiptBandMatch] {
        let call = clean(callsign)
        let date = QSOIdentity.normalizedDate(qsoDate)
        let bands = Set(receiptProbeBands)
        return records.compactMap { record in
            let rawTime = record["TIME_ON"]?.isEmpty == false ? record["TIME_ON"]! : (record["TIME_OFF"] ?? "")
            let time = QSOIdentity.normalizedTime(rawTime)
            let band = QSOIdentity.resolvedBand(record)
            guard QSOIdentity.clean(record["CALL"] ?? "") == call,
                  QSOIdentity.normalizedDate(record["QSO_DATE"] ?? "") == date,
                  time.count == 6,
                  bands.contains(band) else { return nil }
            let qslReceived = QSOIdentity.clean(record["QRZLOG_QSL_RCVD"] ?? "")
            let status = QSOIdentity.clean(record["APP_QRZLOG_STATUS"] ?? "")
            return QRZIncomingReceiptBandMatch(
                band: band,
                mode: QSOIdentity.effectiveMode(record),
                time: time,
                fields: record,
                confirmed: qslReceived == "Y" || ["C", "CONFIRMED"].contains(status)
            )
        }.sorted { ($0.time, $0.band, $0.mode) < ($1.time, $1.band, $1.mode) }
    }

    /// Automatic recovery requires a single confirmed record returned by QRZ itself.
    /// A locally confirmed QSO or a local clock-time coincidence is not sufficient evidence.
    static func uniqueConfirmedQRZReceiptMatch(
        _ matches: [QRZIncomingReceiptBandMatch]
    ) -> QRZIncomingReceiptBandMatch? {
        guard matches.count == 1, let match = matches.first, match.confirmed else { return nil }
        return match
    }

    static func sameReceiptQSOByMinute(_ lhs: [String: String], _ rhs: [String: String]) -> Bool {
        let lhsCall = QSOIdentity.clean(lhs["CALL"] ?? "")
        let rhsCall = QSOIdentity.clean(rhs["CALL"] ?? "")
        let lhsDate = QSOIdentity.normalizedDate(lhs["QSO_DATE"] ?? "")
        let rhsDate = QSOIdentity.normalizedDate(rhs["QSO_DATE"] ?? "")
        let lhsRawTime = lhs["TIME_ON"]?.isEmpty == false ? lhs["TIME_ON"]! : (lhs["TIME_OFF"] ?? "")
        let rhsRawTime = rhs["TIME_ON"]?.isEmpty == false ? rhs["TIME_ON"]! : (rhs["TIME_OFF"] ?? "")
        let lhsTime = QSOIdentity.normalizedTime(lhsRawTime)
        let rhsTime = QSOIdentity.normalizedTime(rhsRawTime)
        let lhsBand = QSOIdentity.resolvedBand(lhs)
        let rhsBand = QSOIdentity.resolvedBand(rhs)
        guard !lhsCall.isEmpty, lhsCall == rhsCall,
              lhsDate.count == 8, lhsDate == rhsDate,
              lhsTime.count == 6, rhsTime.count == 6,
              lhsTime.prefix(4) == rhsTime.prefix(4),
              lhsBand == rhsBand, receiptProbeBands.contains(lhsBand) else { return false }
        return QSOIdentity.areModesCompatible(
            QSOIdentity.effectiveMode(lhs), QSOIdentity.effectiveMode(rhs)
        )
    }

    static func receiptTimeMatchIndexes(
        requestedAt: String,
        qsoDate: String,
        callsign: String,
        records: [[String: String]]
    ) -> (time: String, indexes: [Int])? {
        guard let time = requestedTimeHint(requestedAt: requestedAt, qsoDate: qsoDate) else { return nil }
        let call = clean(callsign)
        guard !call.isEmpty else { return nil }
        let date = QSOIdentity.normalizedDate(qsoDate)
        let bands = Set(receiptProbeBands)
        let indexes = records.enumerated().compactMap { index, record -> Int? in
            let rawTime = record["TIME_ON"]?.isEmpty == false ? record["TIME_ON"]! : (record["TIME_OFF"] ?? "")
            let recordTime = QSOIdentity.normalizedTime(rawTime)
            guard QSOIdentity.clean(record["CALL"] ?? "") == call,
                  QSOIdentity.normalizedDate(record["QSO_DATE"] ?? "") == date,
                  recordTime.count == 6,
                  recordTime.prefix(4) == time.prefix(4),
                  bands.contains(QSOIdentity.resolvedBand(record)) else { return nil }
            return index
        }
        return (time, indexes)
    }

    var fields: [String: String] {
        var values = ["CALL": Self.clean(call), "QSO_DATE": date, "TIME_ON": time,
                      "BAND": Self.clean(band), "MODE": Self.clean(mode), "STATION_CALLSIGN": Self.clean(station)]
        let parents = ["FT4": "MFSK", "JS8": "MFSK", "USB": "SSB", "LSB": "SSB", "PSK31": "PSK"]
        if let parent = parents[Self.clean(mode)] { values["MODE"] = parent; values["SUBMODE"] = Self.clean(mode) }
        if qrzAlreadyLogged == true { values["APP_YAAM_QRZ_VERIFIED_PRESENT"] = "Y" }
        return values
    }
    var problem: String? {
        for value in [call, station] {
            let call = Self.clean(value)
            if call.range(of: #"^[A-Z0-9/]{3,20}$"#, options: .regularExpression) == nil ||
                !call.contains(where: { $0.isLetter }) || !call.contains(where: { $0.isNumber }) {
                return "Enter the actual worked and station callsigns."
            }
        }
        if Self.clean(call) == Self.clean(station) { return "A station cannot log itself."
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        formatter.isLenient = false
        guard date.count == 8, date.allSatisfy({ $0.isASCII && $0.isNumber }),
              let day = formatter.date(from: date), formatter.string(from: day) == date else {
            return "Enter a real UTC date as YYYYMMDD."
        }
        guard [4, 6].contains(time.count), time.allSatisfy({ $0.isASCII && $0.isNumber }),
              let hour = Int(time.prefix(2)), hour < 24,
              let minute = Int(time.dropFirst(2).prefix(2)), minute < 60,
              time.count == 4 || (Int(time.suffix(2)) ?? 60) < 60 else {
            return "Enter the actual UTC time as HHMM or HHMMSS; unknown time cannot be sent."
        }
        let bands: Set<String> = ["2190M", "630M", "560M", "160M", "80M", "60M", "40M", "30M", "20M", "17M", "15M", "12M", "10M", "8M", "6M", "5M", "4M", "2M", "1.25M", "70CM", "33CM", "23CM", "13CM", "9CM", "6CM", "3CM", "1.25CM", "6MM", "4MM", "2.5MM", "2MM", "1MM", "SUBMM"]
        guard bands.contains(Self.clean(band)) else { return "Enter the actual ADIF band, for example 20M."
        }
        let modes: Set<String> = ["AM", "ARDOP", "ATV", "C4FM", "CHIP", "CLO", "CONTESTI", "CW", "DIGITALVOICE", "DOMINO", "DSTAR", "FAX", "FM", "FSK441", "FT4", "FT8", "HELL", "ISCAT", "JS8", "JT4", "JT6M", "JT9", "JT44", "JT65", "LSB", "MFSK", "MSK144", "MT63", "OLIVIA", "OPERA", "PAC", "PAX", "PKT", "PSK", "PSK31", "PSK2K", "Q15", "Q65", "QRA64", "ROS", "RTTY", "RTTYM", "SSB", "SSTV", "T10", "THOR", "THRB", "TOR", "USB", "V4", "VOI", "WINMOR", "WSPR"]
        guard modes.contains(Self.clean(mode)) else {
            return "Enter the actual ADIF mode, for example SSB or FT8."
        }
        guard !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Record the source of the actual details: local notes, log or operator reply."
        }
        guard verified else { return "Review the local candidates and explicitly verify these actual contact details."
        }
        return nil
    }
    /// Reopened legacy records may spell a band/mode differently or include seconds. Compare canonical identity,
    /// while still rejecting invalid edits, changed evidence and an unsaved QRZ-presence assertion.
    func matchesSavedContact(_ saved: [String: String]) -> Bool {
        var checked = self
        checked.verified = true
        guard checked.problem == nil else { return false }
        return QSOIdentity.exactKey(fields: fields) == QSOIdentity.exactKey(fields: saved) &&
            Self.clean(saved["STATION_CALLSIGN"] ?? "") == Self.clean(station) &&
            saved["APP_YAAM_INCOMING_EVIDENCE"] == evidence &&
            (qrzAlreadyLogged == true) == (saved["APP_YAAM_QRZ_VERIFIED_PRESENT"] == "Y")
    }

    func detailsRequest(myCall: String) -> String {
        "Hello \(Self.clean(call)),\n\nI am reviewing your QRZ Incoming request for \(date.isEmpty ? "an unspecified date" : date). It may be missing from my log or have inconsistent details. Could you send the actual UTC date and time, band/frequency, mode and the callsign/location you worked? I will compare them with my own records before logging or submitting anything.\n\n73, \(myCall)"
    }
}

/// Observed activity only. A window does not establish that the requested QSO occurred.
nonisolated struct IncomingActivityWindow: Equatable, Identifiable, Sendable {
    let band: String
    let start: String
    let end: String
    let count: Int
    let matchingCallCount: Int
    var id: String { "\(band)|\(start)|\(end)" }
}

nonisolated enum IncomingActivitySearch {
    /// Group actual UTC start times into narrow, band-specific windows. The caller
    /// supplies only the active station's records. Never use Request Received as a QSO time.
    static func windows(records: [[String: String]], date: String, callsign: String) -> [IncomingActivityWindow] {
        let day = QSOIdentity.normalizedDate(date)
        let call = QSOIdentity.clean(callsign)
        guard day.count == 8, IncomingContactReview.requestedTimeHint(
            requestedAt: day + " 00:00:00", qsoDate: day
        ) != nil else { return [] }
        struct Event {
            let seconds: Int
            let time: String
            let sameCall: Bool
        }
        var bands: [String: [Event]] = [:]
        for record in records where QSOIdentity.normalizedDate(record["QSO_DATE"] ?? "") == day {
            let raw = (record["TIME_ON"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard raw.range(of: #"^(?:[0-9]{4}|[0-9]{6}|[0-9]{2}:[0-9]{2}(?::[0-9]{2})?)$"#, options: .regularExpression) != nil else { continue }
            let time = QSOIdentity.normalizedTime(raw)
            let band = QSOIdentity.resolvedBand(record)
            guard !band.isEmpty, let seconds = QSOIdentity.secondsFromMidnight(["TIME_ON": time]) else { continue }
            bands[band, default: []].append(Event(seconds: seconds, time: time,
                sameCall: !call.isEmpty && QSOIdentity.clean(record["CALL"] ?? "") == call))
        }
        var result: [IncomingActivityWindow] = []
        for (band, events) in bands {
            let sorted = events.sorted { $0.seconds < $1.seconds }
            var group: [Event] = []
            func finish() {
                guard let first = group.first, let last = group.last else { return }
                result.append(IncomingActivityWindow(band: band, start: first.time, end: last.time,
                    count: group.count, matchingCallCount: group.filter(\.sameCall).count))
            }
            for event in sorted {
                if let first = group.first, let last = group.last,
                   event.seconds - first.seconds > 600 || event.seconds - last.seconds > 300 {
                    finish()
                    group.removeAll(keepingCapacity: true)
                }
                group.append(event)
            }
            finish()
        }
        return result.sorted {
            if $0.matchingCallCount != $1.matchingCallCount { return $0.matchingCallCount > $1.matchingCallCount }
            if $0.count != $1.count { return $0.count > $1.count }
            return ($0.start, $0.band) < ($1.start, $1.band)
        }
    }
}

nonisolated enum IncomingRecoveryUploadOutcome {
    static func requiresFollowUp(_ status: String) -> Bool {
        ["problem", "nothing uploaded", "not checked", "another upload is running"].contains {
            status.localizedCaseInsensitiveContains($0)
        }
    }
}

nonisolated struct QRZIncomingReceiptBandMatch: Equatable, Sendable {
    let band: String
    let mode: String
    let time: String
    let fields: [String: String]
    let confirmed: Bool
}

nonisolated enum QRZIncomingReceiptCheck: Sendable {
    case checked(matches: [QRZIncomingReceiptBandMatch], sameDayCandidates: [QRZIncomingReceiptBandMatch])
    case unavailable(String)
}
