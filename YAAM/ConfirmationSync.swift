//
//  ConfirmationSync.swift
//  YAAM
//

import Foundation

nonisolated struct ConfirmationSyncCheckpoint: Codable, Equatable, Sendable {
    var baselineCompleted = false
    var lotwCursor: String?
    var lastSuccess: Date?
    var qrzConfirmedCount: Int?
}

nonisolated enum ConfirmationSyncCheckpointStore {
    // v4 invalidates exact-cursor checkpoints that could skip late local imports.
    private static let schema = "v4"

    static func load(profileID: UUID, source: SyncSource) -> ConfirmationSyncCheckpoint {
        guard let data = UserDefaults.standard.data(forKey: key(profileID: profileID, source: source)),
              let checkpoint = try? JSONDecoder().decode(ConfirmationSyncCheckpoint.self, from: data) else {
            return ConfirmationSyncCheckpoint()
        }
        return checkpoint
    }

    static func save(_ checkpoint: ConfirmationSyncCheckpoint, profileID: UUID, source: SyncSource) {
        guard let data = try? JSONEncoder().encode(checkpoint) else { return }
        UserDefaults.standard.set(data, forKey: key(profileID: profileID, source: source))
    }

    static func invalidate(profileID: UUID, sources: Set<SyncSource> = [.lotw, .qrz]) {
        for source in sources {
            UserDefaults.standard.removeObject(forKey: key(profileID: profileID, source: source))
        }
    }

    private static func key(profileID: UUID, source: SyncSource) -> String {
        "confirmationSync.\(schema).\(profileID.uuidString).\(source.rawValue)"
    }
}

nonisolated enum ConfirmationSyncPolicy {
    // Re-reading a small overlap makes incremental sync resilient to provider delays,
    // clock boundaries, and QSOs imported after an earlier provider sync.
    static let replayWindow: TimeInterval = 14 * 24 * 60 * 60

    static func replayDate(_ date: Date?) -> Date? {
        date?.addingTimeInterval(-replayWindow)
    }

    static func replayLoTWCursor(_ cursor: String?) -> String? {
        guard let cursor,
              let date = parseLoTWCursor(cursor) else { return cursor }
        return formatLoTWCursor(date.addingTimeInterval(-replayWindow))
    }

    static func needsQRZFullReconciliation(
        modifiedSince: Date?,
        knownConfirmedCount: Int?,
        serverConfirmedCount: Int?
    ) -> Bool {
        guard modifiedSince != nil, let serverConfirmedCount, let knownConfirmedCount else { return false }
        return serverConfirmedCount < knownConfirmedCount
    }

    private static func parseLoTWCursor(_ value: String) -> Date? {
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    private static func formatLoTWCursor(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

nonisolated struct ConfirmationFetchOutcome: Sendable {
    let source: SyncSource
    let records: [[String: String]]
    let nextCursor: String?
    let reportedCount: Int?
    let accountConfirmedCount: Int?
    let pageCount: Int
    let detail: String

    init(
        source: SyncSource,
        records: [[String: String]],
        nextCursor: String?,
        reportedCount: Int? = nil,
        accountConfirmedCount: Int? = nil,
        pageCount: Int = 1,
        detail: String
    ) {
        self.source = source
        self.records = records
        self.nextCursor = nextCursor
        self.reportedCount = reportedCount
        self.accountConfirmedCount = accountConfirmedCount
        self.pageCount = pageCount
        self.detail = detail
    }
}

nonisolated struct ConfirmationFetchAttempt: Sendable {
    let outcome: ConfirmationFetchOutcome?
    let errorMessage: String?

    static let skipped = ConfirmationFetchAttempt(outcome: nil, errorMessage: nil)
}

nonisolated enum TargetedProviderCheckState: Sendable, Equatable {
    case confirmed
    case uploadedPending
    case absent
    case unavailable(String)

    var statusDescription: String {
        switch self {
        case .confirmed: return "confirmed"
        case .uploadedPending: return "uploaded, awaiting confirmation"
        case .absent: return "not found"
        case .unavailable(let reason): return "not checked (\(reason))"
        }
    }
}

nonisolated struct TargetedQSOConfirmationCheck: Sendable {
    var lotw: TargetedProviderCheckState
    var qrz: TargetedProviderCheckState
}

nonisolated enum ConfirmationDownloadError: LocalizedError, Sendable {
    case invalidEndpoint
    case invalidResponse(String)
    case service(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "The confirmation service address is invalid."
        case .invalidResponse(let message), .service(let message):
            return message
        }
    }
}

nonisolated enum ConfirmationDownloadService {
    private static let qrzPageSize = 250

    static func attemptLoTW(
        enabled: Bool,
        username: String,
        password: String,
        cursor: String?,
        ownCallsign: String,
        userAgent: String
    ) async -> ConfirmationFetchAttempt {
        guard enabled else { return .skipped }
        do {
            return ConfirmationFetchAttempt(
                outcome: try await fetchLoTW(
                    username: username,
                    password: password,
                    cursor: cursor,
                    ownCallsign: ownCallsign,
                    userAgent: userAgent
                ),
                errorMessage: nil
            )
        } catch {
            return ConfirmationFetchAttempt(outcome: nil, errorMessage: error.localizedDescription)
        }
    }

    static func attemptQRZ(
        enabled: Bool,
        apiKey: String,
        modifiedSince: Date?,
        knownConfirmedCount: Int?,
        userAgent: String
    ) async -> ConfirmationFetchAttempt {
        guard enabled else { return .skipped }
        do {
            let serverConfirmedCount: Int?
            if modifiedSince == nil {
                serverConfirmedCount = nil
            } else {
                serverConfirmedCount = try? await fetchQRZConfirmedCount(
                    apiKey: apiKey,
                    userAgent: userAgent
                )
            }
            let reconcileFullHistory = ConfirmationSyncPolicy.needsQRZFullReconciliation(
                modifiedSince: modifiedSince,
                knownConfirmedCount: knownConfirmedCount,
                serverConfirmedCount: serverConfirmedCount
            )
            let requestedModifiedSince = reconcileFullHistory ? nil : modifiedSince
            let fetched = try await fetchQRZ(
                apiKey: apiKey,
                modifiedSince: requestedModifiedSince,
                expectedTotalCount: requestedModifiedSince == nil ? serverConfirmedCount : nil,
                userAgent: userAgent
            )
            let detail = reconcileFullHistory
                ? "QRZ now reports \(serverConfirmedCount ?? fetched.reportedCount ?? fetched.records.count) confirmed record(s); YAAM reconciled the full QRZ confirmation history in \(fetched.pageCount) page(s)."
                : fetched.detail
            let accountConfirmedCount = serverConfirmedCount ?? fetched.reportedCount ?? fetched.records.count
            return ConfirmationFetchAttempt(
                outcome: ConfirmationFetchOutcome(
                    source: fetched.source,
                    records: fetched.records,
                    nextCursor: fetched.nextCursor,
                    reportedCount: fetched.reportedCount,
                    accountConfirmedCount: accountConfirmedCount,
                    pageCount: fetched.pageCount,
                    detail: detail
                ),
                errorMessage: nil
            )
        } catch {
            return ConfirmationFetchAttempt(outcome: nil, errorMessage: error.localizedDescription)
        }
    }

    static func fetchLoTW(
        username: String,
        password: String,
        cursor: String?,
        ownCallsign: String,
        userAgent: String
    ) async throws -> ConfirmationFetchOutcome {
        guard var components = URLComponents(string: "https://lotw.arrl.org/lotwuser/lotwreport.adi") else {
            throw ConfirmationDownloadError.invalidEndpoint
        }
        var queryItems = [
            URLQueryItem(name: "login", value: username),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "qso_query", value: "1"),
            URLQueryItem(name: "qso_qsl", value: "yes"),
            URLQueryItem(name: "qso_qslsince", value: cursor ?? "1900-01-01"),
            URLQueryItem(name: "qso_qsldetail", value: "yes"),
            URLQueryItem(name: "qso_withown", value: "yes")
        ]
        let normalizedOwnCallsign = ownCallsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !normalizedOwnCallsign.isEmpty {
            queryItems.append(URLQueryItem(name: "qso_owncall", value: normalizedOwnCallsign))
        }
        FormURLEncoding.setQuery(queryItems, on: &components)
        guard let url = components.url else { throw ConfirmationDownloadError.invalidEndpoint }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 90)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)

        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ConfirmationDownloadError.invalidResponse("LoTW returned an unreadable response.")
        }
        let lower = text.lowercased()
        if lower.contains("invalid password") || lower.contains("access denied") || lower.contains("password incorrect") {
            throw ConfirmationDownloadError.service("LoTW rejected the saved username or password.")
        }
        guard lower.contains("<eoh") else {
            throw ConfirmationDownloadError.invalidResponse("LoTW did not return a valid ADIF report.")
        }

        let (_, records) = parseADIF(content: text)
        let nextCursor = adifHeaderValue(named: "APP_LOTW_LASTQSL", in: text)
            ?? adifHeaderValue(named: "APP_LoTW_LASTQSL", in: text)
        let reportedCount = adifHeaderValue(named: "APP_LOTW_NUMREC", in: text).flatMap(Int.init)
        if let reportedCount, records.count < reportedCount {
            throw ConfirmationDownloadError.invalidResponse(
                "LoTW reported \(reportedCount) confirmation record(s), but only \(records.count) were decoded. The baseline was not saved as complete."
            )
        }
        return ConfirmationFetchOutcome(
            source: .lotw,
            records: records,
            nextCursor: nextCursor,
            reportedCount: reportedCount,
            detail: "LoTW returned \(records.count) confirmed QSL record(s) for \(normalizedOwnCallsign.isEmpty ? "the account" : normalizedOwnCallsign)."
        )
    }

    /// Reads one QSO's LoTW upload and confirmation records. A successful empty response is distinct from a
    /// transport/authentication/ADIF failure, so callers can only offer a retry after a complete read.
    static func checkLoTW(
        fields: [String: String],
        username: String,
        password: String,
        ownCallsign: String,
        userAgent: String
    ) async throws -> TargetedProviderCheckState {
        let confirmed = try await fetchTargetedLoTW(
            fields: fields, username: username, password: password, ownCallsign: ownCallsign,
            qsl: "yes", userAgent: userAgent
        )
        let confirmedMatches = confirmed.filter { isSameTargetQSO(fields, $0) }
        if confirmedMatches.count > 1 {
            throw ConfirmationDownloadError.service("LoTW returned multiple contacts matching this QSO; review the log before retrying.")
        }
        if !confirmedMatches.isEmpty { return .confirmed }
        if confirmed.contains(where: { couldBeTargetQSO(fields, $0) }) {
            throw ConfirmationDownloadError.service("LoTW returned a possible match with incomplete or conflicting identity data; no retry is available.")
        }

        let uploaded = try await fetchTargetedLoTW(
            fields: fields, username: username, password: password, ownCallsign: ownCallsign,
            qsl: "no", userAgent: userAgent
        )
        let uploadedMatches = uploaded.filter { isSameTargetQSO(fields, $0) }
        if uploadedMatches.count > 1 {
            throw ConfirmationDownloadError.service("LoTW returned multiple contacts matching this QSO; review the log before retrying.")
        }
        if uploadedMatches.isEmpty, uploaded.contains(where: { couldBeTargetQSO(fields, $0) }) {
            throw ConfirmationDownloadError.service("LoTW returned a possible match with incomplete or conflicting identity data; no retry is available.")
        }
        return uploadedMatches.isEmpty ? .absent : .uploadedPending
    }

    private static func fetchTargetedLoTW(
        fields: [String: String], username: String, password: String, ownCallsign: String,
        qsl: String, userAgent: String
    ) async throws -> [[String: String]] {
        let date = QSOIdentity.normalizedDate(fields["QSO_DATE"] ?? "")
        let call = QSOIdentity.clean(fields["CALL"] ?? "")
        guard date.count == 8, !call.isEmpty,
              !QSOIdentity.resolvedBand(fields).isEmpty,
              QSOIdentity.secondsFromMidnight(fields) != nil else {
            throw ConfirmationDownloadError.service("This QSO needs a valid callsign, date, time and band before it can be checked on LoTW.")
        }
        guard var components = URLComponents(string: "https://lotw.arrl.org/lotwuser/lotwreport.adi") else {
            throw ConfirmationDownloadError.invalidEndpoint
        }
        let items = [
            URLQueryItem(name: "login", value: username),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "qso_query", value: "1"),
            URLQueryItem(name: "qso_qsl", value: qsl),
            URLQueryItem(name: "qso_callsign", value: call),
            URLQueryItem(name: "qso_owncall", value: ownCallsign),
            URLQueryItem(name: "qso_startdate", value: serviceDate(date, dayOffset: -1, separator: "-")),
            URLQueryItem(name: "qso_enddate", value: serviceDate(date, dayOffset: 1, separator: "-")),
            URLQueryItem(name: "qso_withown", value: "yes")
        ]
        FormURLEncoding.setQuery(items, on: &components)
        guard let url = components.url else { throw ConfirmationDownloadError.invalidEndpoint }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 90)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ConfirmationDownloadError.invalidResponse("LoTW returned an unreadable response.")
        }
        let lower = text.lowercased()
        if lower.contains("invalid password") || lower.contains("access denied") || lower.contains("password incorrect") {
            throw ConfirmationDownloadError.service("LoTW rejected the saved username or password.")
        }
        guard lower.contains("<eoh") else {
            throw ConfirmationDownloadError.invalidResponse("LoTW did not return a valid ADIF report; no upload retry is available.")
        }
        let (_, records) = parseADIF(content: text)
        if let count = adifHeaderValue(named: "APP_LOTW_NUMREC", in: text).flatMap(Int.init), records.count < count {
            throw ConfirmationDownloadError.invalidResponse("LoTW returned an incomplete result; no upload retry is available.")
        }
        return records
    }

    /// QRZ FETCH with STATUS:ALL lets YAAM tell an existing unconfirmed log entry from a missing one.
    static func checkQRZ(fields: [String: String], apiKey: String, userAgent: String) async throws -> TargetedProviderCheckState {
        let date = QSOIdentity.normalizedDate(fields["QSO_DATE"] ?? "")
        let call = QSOIdentity.clean(fields["CALL"] ?? "")
        guard date.count == 8, !call.isEmpty, !QSOIdentity.resolvedBand(fields).isEmpty,
              QSOIdentity.secondsFromMidnight(fields) != nil else {
            throw ConfirmationDownloadError.service("This QSO needs a valid callsign, date, time and band before it can be checked on QRZ.")
        }
        guard let endpoint = URL(string: "https://logbook.qrz.com/api") else { throw ConfirmationDownloadError.invalidEndpoint }
        let startDay = serviceDate(date, dayOffset: -1, separator: "-")
        let endDay = serviceDate(date, dayOffset: 1, separator: "-")
        let options = ["TYPE:ADIF", "STATUS:ALL", "CALL:\(call)", "BETWEEN:\(startDay)+\(endDay)", "MAX:100"]
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody([
            URLQueryItem(name: "KEY", value: apiKey),
            URLQueryItem(name: "ACTION", value: "FETCH"),
            URLQueryItem(name: "OPTION", value: options.joined(separator: ","))
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ConfirmationDownloadError.invalidResponse("QRZ returned an unreadable response.")
        }
        let reply = parseQRZResponse(raw)
        if reply.result != "OK" {
            let noRecords = reply.count == 0 && (reply.reason.localizedCaseInsensitiveContains("no record") ||
                reply.reason.localizedCaseInsensitiveContains("not found") || (reply.reason.isEmpty && reply.adif.isEmpty))
            if noRecords { return .absent }
            throw ConfirmationDownloadError.service(reply.reason.isEmpty ? "QRZ Logbook returned RESULT=\(reply.result)." : "QRZ Logbook: \(reply.reason)")
        }
        if reply.count >= 100 {
            throw ConfirmationDownloadError.invalidResponse("QRZ returned a full 100-record result for this filter; narrow the QSO details before retrying.")
        }
        let (_, records) = parseADIF(content: reply.adif)
        if records.isEmpty, reply.count > 0 {
            throw ConfirmationDownloadError.invalidResponse("QRZ returned records that could not be decoded; no upload retry is available.")
        }
        if reply.count > records.count {
            throw ConfirmationDownloadError.invalidResponse("QRZ returned an incomplete filtered result; no upload retry is available.")
        }
        let matches = records.filter { isSameTargetQSO(fields, $0) }
        guard matches.count <= 1 else {
            throw ConfirmationDownloadError.service("QRZ returned multiple contacts matching this QSO; review the log before retrying.")
        }
        if matches.isEmpty, records.contains(where: { couldBeTargetQSO(fields, $0) }) {
            throw ConfirmationDownloadError.service("QRZ returned a possible match with incomplete or conflicting identity data; no retry is available.")
        }
        guard let match = matches.first else { return .absent }
        let status = QSLUploadStatus.value(match, "APP_QRZLOG_STATUS")
        let confirmed = QSLUploadStatus.value(match, "QRZLOG_QSL_RCVD") == "Y" || status == "C" || status == "CONFIRMED"
        return confirmed ? .confirmed : .uploadedPending
    }

    /// Read-only QRZ lookup for all supported bands at one request-time hint.
    /// This fetches existing ADIF records and never submits a QSO.
    static func fetchQRZReceiptRecords(callsign: String, qsoDate: String, apiKey: String, userAgent: String, allDates: Bool = false) async throws -> [[String: String]] {
        let call = QSOIdentity.clean(callsign)
        let date = QSOIdentity.normalizedDate(qsoDate)
        guard call.range(of: #"^[A-Z0-9/]{3,}$"#, options: .regularExpression) != nil, date.count == 8,
              let endpoint = URL(string: "https://logbook.qrz.com/api") else {
            throw ConfirmationDownloadError.service("The callsign or QSO date is invalid.")
        }
        let day = serviceDate(date, dayOffset: 0, separator: "-")
        var options = ["TYPE:ADIF", "STATUS:ALL", "CALL:\(call)", "MAX:100"]
        if !allDates { options.append("BETWEEN:\(day)+\(day)") }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody([
            URLQueryItem(name: "KEY", value: apiKey),
            URLQueryItem(name: "ACTION", value: "FETCH"),
            URLQueryItem(name: "OPTION", value: options.joined(separator: ","))
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response)
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ConfirmationDownloadError.invalidResponse("QRZ returned an unreadable response.")
        }
        let reply = parseQRZResponse(raw)
        if reply.result != "OK" {
            let noRecords = reply.count == 0 && (reply.reason.localizedCaseInsensitiveContains("no record") ||
                reply.reason.localizedCaseInsensitiveContains("not found") || (reply.reason.isEmpty && reply.adif.isEmpty))
            if noRecords { return [] }
            throw ConfirmationDownloadError.service(reply.reason.isEmpty ? "QRZ Logbook returned RESULT=\(reply.result)." : "QRZ Logbook: \(reply.reason)")
        }
        if reply.count >= 100 {
            throw ConfirmationDownloadError.invalidResponse("QRZ returned a full 100-record result for this date. The result may be incomplete.")
        }
        let (_, records) = parseADIF(content: reply.adif)
        if (reply.count > 0 && records.isEmpty) || reply.count > records.count {
            throw ConfirmationDownloadError.invalidResponse("QRZ returned an incomplete or unreadable result.")
        }
        return records
    }

    private static func couldBeTargetQSO(_ lhs: [String: String], _ rhs: [String: String]) -> Bool {
        guard QSOIdentity.clean(lhs["CALL"] ?? "") == QSOIdentity.clean(rhs["CALL"] ?? ""),
              !QSOIdentity.clean(lhs["CALL"] ?? "").isEmpty else { return false }
        let lhsBand = QSOIdentity.resolvedBand(lhs)
        let rhsBand = QSOIdentity.resolvedBand(rhs)
        if !lhsBand.isEmpty, !rhsBand.isEmpty, lhsBand != rhsBand { return false }
        let lhsMode = QSOIdentity.effectiveMode(lhs)
        let rhsMode = QSOIdentity.effectiveMode(rhs)
        if !lhsMode.isEmpty, !rhsMode.isEmpty, !QSOIdentity.areModesCompatible(lhsMode, rhsMode) { return false }
        if QSOIdentity.secondsFromMidnight(rhs) != nil {
            return QSOIdentity.bestToleranceMatch(incoming: lhs, candidates: [rhs], toleranceSeconds: 30 * 60) != nil
        }
        guard let lhsDate = adifDay(lhs["QSO_DATE"] ?? ""), let rhsDate = adifDay(rhs["QSO_DATE"] ?? "") else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return abs(calendar.dateComponents([.day], from: lhsDate, to: rhsDate).day ?? 99) <= 1
    }

    private static func adifDay(_ value: String) -> Date? {
        let digits = QSOIdentity.normalizedDate(value)
        guard digits.count == 8 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        return formatter.date(from: digits)
    }

    private static func isSameTargetQSO(_ lhs: [String: String], _ rhs: [String: String]) -> Bool {
        let call = QSOIdentity.clean(lhs["CALL"] ?? "")
        guard !call.isEmpty, QSOIdentity.clean(rhs["CALL"] ?? "") == call,
              QSOIdentity.normalizedDate(rhs["QSO_DATE"] ?? "").count == 8,
              QSOIdentity.secondsFromMidnight(rhs) != nil,
              QSOIdentity.resolvedBand(lhs) == QSOIdentity.resolvedBand(rhs),
              QSOIdentity.areModesCompatible(QSOIdentity.effectiveMode(lhs), QSOIdentity.effectiveMode(rhs)) else { return false }
        return QSOIdentity.bestToleranceMatch(incoming: lhs, candidates: [rhs], toleranceSeconds: 30 * 60) != nil
    }

    private static func serviceDate(_ value: String, dayOffset: Int, separator: String = "") -> String {
        let digits = QSOIdentity.normalizedDate(value)
        guard digits.count == 8 else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let parsed = formatter.date(from: digits),
              let shifted = calendar.date(byAdding: .day, value: dayOffset, to: parsed) else { return "" }
        let adif = formatter.string(from: shifted)
        guard separator == "-" else { return adif }
        return "\(adif.prefix(4))-\(adif.dropFirst(4).prefix(2))-\(adif.suffix(2))"
    }

    static func fetchQRZ(
        apiKey: String,
        modifiedSince: Date?,
        expectedTotalCount: Int? = nil,
        userAgent: String
    ) async throws -> ConfirmationFetchOutcome {
        guard let endpoint = URL(string: "https://logbook.qrz.com/api") else {
            throw ConfirmationDownloadError.invalidEndpoint
        }

        var allRecords: [[String: String]] = []
        var afterLogID = 0
        var page = 0
        let modifiedSinceValue = modifiedSince.map(qrzDateFormatter.string(from:))

        while page < 2_000 {
            page += 1
            var options = [
                "TYPE:ADIF",
                "STATUS:CONFIRMED",
                "MAX:\(qrzPageSize)",
                "AFTERLOGID:\(afterLogID)"
            ]
            if let modifiedSinceValue { options.append("MODSINCE:\(modifiedSinceValue)") }

            var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 90)
            request.httpMethod = "POST"
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = formBody([
                URLQueryItem(name: "KEY", value: apiKey),
                URLQueryItem(name: "ACTION", value: "FETCH"),
                URLQueryItem(name: "OPTION", value: options.joined(separator: ","))
            ])

            let (data, httpResponse) = try await URLSession.shared.data(for: request)
            try validateHTTP(httpResponse)
            guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                throw ConfirmationDownloadError.invalidResponse("QRZ returned an unreadable response.")
            }
            let parsedResponse = parseQRZResponse(raw)
            let result = parsedResponse.result
            let count = parsedResponse.count
            let reason = parsedResponse.reason

            if result != "OK" {
                let noRecords = count == 0 && (
                    reason.localizedCaseInsensitiveContains("no record") ||
                    reason.localizedCaseInsensitiveContains("not found") ||
                    (reason.isEmpty && parsedResponse.adif.isEmpty)
                )
                if noRecords {
                    break
                }
                throw ConfirmationDownloadError.service(
                    reason.isEmpty ? "QRZ Logbook returned RESULT=\(result)." : "QRZ Logbook: \(reason)"
                )
            }

            let (_, pageRecords) = parseADIF(content: parsedResponse.adif)
            if pageRecords.isEmpty {
                if count == 0 { break }
                throw ConfirmationDownloadError.invalidResponse(
                    "QRZ reported \(count) matching record(s), but the ADIF payload on page \(page) could not be decoded."
                )
            }
            allRecords.append(contentsOf: pageRecords)

            if let expectedTotalCount, allRecords.count >= expectedTotalCount {
                break
            }

            guard pageRecords.count >= qrzPageSize else {
                break
            }

            let logIDs = pageRecords.compactMap { record -> Int? in
                let rawValue = record["APP_QRZLOG_LOGID"] ?? record["APP_QRZ_LOGID"] ?? record["LOGID"]
                return rawValue.flatMap { Int($0.filter(\.isNumber)) }
            }
            guard let highestLogID = logIDs.max(), highestLogID >= afterLogID else {
                throw ConfirmationDownloadError.invalidResponse(
                    "QRZ returned a full page without APP_QRZLOG_LOGID, so the remaining confirmation history could not be paged safely."
                )
            }
            afterLogID = highestLogID + 1
        }

        if page >= 2_000 {
            throw ConfirmationDownloadError.invalidResponse("QRZ confirmation paging exceeded the safety limit.")
        }
        if let expectedTotalCount, allRecords.count < expectedTotalCount {
            throw ConfirmationDownloadError.invalidResponse(
                "QRZ reported \(expectedTotalCount) matching record(s), but only \(allRecords.count) were downloaded. The baseline was not saved as complete."
            )
        }

        return ConfirmationFetchOutcome(
            source: .qrz,
            records: allRecords,
            nextCursor: nil,
            reportedCount: expectedTotalCount ?? allRecords.count,
            accountConfirmedCount: expectedTotalCount ?? (modifiedSince == nil ? allRecords.count : nil),
            pageCount: page,
            detail: "QRZ returned \(allRecords.count) confirmed logbook record(s) in \(page) page(s)."
        )
    }

    private static func fetchQRZConfirmedCount(
        apiKey: String,
        userAgent: String
    ) async throws -> Int {
        guard let endpoint = URL(string: "https://logbook.qrz.com/api") else {
            throw ConfirmationDownloadError.invalidEndpoint
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody([
            URLQueryItem(name: "KEY", value: apiKey),
            URLQueryItem(name: "ACTION", value: "FETCH"),
            URLQueryItem(name: "OPTION", value: "TYPE:LOGIDS,STATUS:CONFIRMED,MAX:0")
        ])

        let (data, httpResponse) = try await URLSession.shared.data(for: request)
        try validateHTTP(httpResponse)
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ConfirmationDownloadError.invalidResponse("QRZ returned an unreadable response.")
        }
        let response = parseQRZResponse(raw)
        if response.result == "OK" { return response.count }
        let noRecords = response.count == 0 && (
            response.reason.localizedCaseInsensitiveContains("no record") ||
            response.reason.localizedCaseInsensitiveContains("not found") ||
            (response.reason.isEmpty && response.adif.isEmpty)
        )
        if noRecords {
            return 0
        }
        throw ConfirmationDownloadError.service(
            response.reason.isEmpty ? "QRZ Logbook returned RESULT=\(response.result)." : "QRZ Logbook: \(response.reason)"
        )
    }

    private static let qrzDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func validateHTTP(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw ConfirmationDownloadError.service("The service returned HTTP \(http.statusCode).")
        }
    }

    private static func formBody(_ items: [URLQueryItem]) -> Data? {
        FormURLEncoding.body(items)
    }

    private static func formValues(_ raw: String) -> [String: String] {
        var values: [String: String] = [:]
        for component in raw.split(separator: "&", omittingEmptySubsequences: false) {
            let pair = component.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let rawKey = pair.first else { continue }
            let rawValue = pair.count > 1 ? String(pair[1]) : ""
            let key = decodeFormComponent(String(rawKey)).uppercased()
            values[key] = decodeFormComponent(rawValue)
        }
        return values
    }

    static func parseQRZResponse(_ raw: String) -> (result: String, count: Int, reason: String, adif: String) {
        let adifMarker = raw.range(of: "ADIF=", options: .caseInsensitive)
        let metadataText = adifMarker.map { String(raw[..<$0.lowerBound]) } ?? raw
        let values = formValues(metadataText)
        let rawADIF = adifMarker.map { String(raw[$0.upperBound...]) } ?? ""
        let decodedADIF = decodeHTMLEntities(decodeFormComponent(rawADIF))
        return (
            result: (values["RESULT"] ?? "").uppercased(),
            count: Int(values["COUNT"] ?? "0") ?? 0,
            reason: values["REASON"] ?? values["MESSAGE"] ?? "",
            adif: decodedADIF
        )
    }

    private static func decodeFormComponent(_ value: String) -> String {
        value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? value
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&lt;", with: "<", options: .caseInsensitive)
            .replacingOccurrences(of: "&gt;", with: ">", options: .caseInsensitive)
            .replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
            .replacingOccurrences(of: "&quot;", with: "\"", options: .caseInsensitive)
            .replacingOccurrences(of: "&#39;", with: "'", options: .caseInsensitive)
    }

    private static func adifHeaderValue(named name: String, in text: String) -> String? {
        let escapedName = NSRegularExpression.escapedPattern(for: name)
        let pattern = "<\\s*\(escapedName)\\s*:\\s*(\\d+)(?:[^>]*)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let searchRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: searchRange),
              let tagRange = Range(match.range(at: 0), in: text),
              let lengthRange = Range(match.range(at: 1), in: text),
              let length = Int(text[lengthRange]) else { return nil }
        let valueStart = tagRange.upperBound
        guard let valueEnd = text.index(valueStart, offsetBy: length, limitedBy: text.endIndex) else { return nil }
        return String(text[valueStart..<valueEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct ConfirmationMergeResult: Sendable {
    let records: [QSORecordModel]
    let lotwChanged: Int
    let qrzChanged: Int
    let lotwMatched: Int
    let qrzMatched: Int
    let lotwUnmatched: Int
    let qrzUnmatched: Int
    let lotwUnmatchedRecords: [[String: String]]
    let qrzUnmatchedRecords: [[String: String]]
    let changedRecordIDs: Set<UUID>
    /// QSOs that only got QRZCOM_QSO_DOWNLOAD_STATUS=Y: saved, but not counted as changed or newly confirmed.
    let fieldOnlyRecordIDs: Set<UUID>
}

nonisolated enum ConfirmationMergeEngine {
    // LoTW itself accepts QSO start times within 30 minutes of each other.
    private static let maximumTimeDifference = 30 * 60

    static func merge(
        localRecords: [QSORecordModel],
        lotwRecords: [[String: String]],
        qrzRecords: [[String: String]]
    ) -> ConfirmationMergeResult {
        var output = localRecords
        let index = Dictionary(grouping: output.indices, by: { baseKey(output[$0].fields) })
        var changedIDs = Set<UUID>()
        var fieldOnlyIDs = Set<UUID>()
        var lotwChanged = 0
        var qrzChanged = 0
        var lotwMatched = 0
        var qrzMatched = 0
        var lotwClaimed = Set<Int>()
        var qrzClaimed = Set<Int>()
        var lotwUnmatchedRecords: [[String: String]] = []
        var qrzUnmatchedRecords: [[String: String]] = []

        for incoming in lotwRecords {
            guard let target = bestMatch(incoming, in: output, index: index, excluding: lotwClaimed) else {
                lotwUnmatchedRecords.append(incoming)
                continue
            }
            lotwClaimed.insert(target)
            lotwMatched += 1
            var changed = false
            changed = set("LOTW_QSL_RCVD", to: "Y", in: &output[target]) || changed
            changed = set("QSL_RCVD", to: "Y", in: &output[target]) || changed
            if let date = confirmationDate(incoming, provider: .lotw) {
                changed = set("LOTW_QSLRDATE", to: date, in: &output[target]) || changed
            }
            if changed {
                lotwChanged += 1
                changedIDs.insert(output[target].id)
            }
        }

        for incoming in qrzRecords {
            guard let target = bestMatch(incoming, in: output, index: index, excluding: qrzClaimed) else {
                qrzUnmatchedRecords.append(incoming)
                continue
            }
            qrzClaimed.insert(target)
            qrzMatched += 1
            var changed = false
            changed = set("QRZLOG_QSL_RCVD", to: "Y", in: &output[target]) || changed
            changed = set("QSL_RCVD", to: "Y", in: &output[target]) || changed
            changed = set("APP_QRZLOG_STATUS", to: "C", in: &output[target]) || changed
            // The ADIF field for "downloaded from QRZ", so other programs know the QSO is in the QRZ logbook. It is
            // not a confirmation, so writing it alone does not count the QSO as changed or newly confirmed.
            let markedDownloaded = set("QRZCOM_QSO_DOWNLOAD_STATUS", to: "Y", in: &output[target])
            if let date = confirmationDate(incoming, provider: .qrz) {
                changed = set("APP_QRZLOG_QSLDATE", to: date, in: &output[target]) || changed
            }
            if changed {
                qrzChanged += 1
                changedIDs.insert(output[target].id)
            } else if markedDownloaded {
                fieldOnlyIDs.insert(output[target].id)
            }
        }

        return ConfirmationMergeResult(
            records: output,
            lotwChanged: lotwChanged,
            qrzChanged: qrzChanged,
            lotwMatched: lotwMatched,
            qrzMatched: qrzMatched,
            lotwUnmatched: lotwUnmatchedRecords.count,
            qrzUnmatched: qrzUnmatchedRecords.count,
            lotwUnmatchedRecords: lotwUnmatchedRecords,
            qrzUnmatchedRecords: qrzUnmatchedRecords,
            changedRecordIDs: changedIDs,
            fieldOnlyRecordIDs: fieldOnlyIDs
        )
    }

    private static func bestMatch(
        _ incoming: [String: String],
        in local: [QSORecordModel],
        index: [String: [Int]],
        excluding claimed: Set<Int>
    ) -> Int? {
        let base = baseKey(incoming)
        let baseParts = base.split(separator: "|", omittingEmptySubsequences: false)
        guard baseParts.count == 2,
            !baseParts[0].isEmpty,
              baseParts[1].count == 8 else { return nil }

        var candidates = index[base]?.filter { !claimed.contains($0) } ?? []
        if candidates.isEmpty, let date = date(baseParts[1]) {
            // Some exports use local time near midnight. Preserve strict matching first,
            // then consider the adjacent UTC day only when the time and radio fields agree.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            let adjacentKeys = [-1, 1].compactMap { offset -> String? in
                guard let adjusted = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
                return "\(baseParts[0])|\(adifDate(adjusted))"
            }
            candidates = adjacentKeys.flatMap { index[$0] ?? [] }.filter { !claimed.contains($0) }
        }
        guard !candidates.isEmpty else { return nil }

        let incomingBand = resolvedBand(incoming)
        if !incomingBand.isEmpty {
            let bandMatches = candidates.filter { resolvedBand(local[$0].fields) == incomingBand }
            if !bandMatches.isEmpty {
                candidates = bandMatches
            } else {
                let missingLocalBand = candidates.filter { resolvedBand(local[$0].fields).isEmpty }
                guard !missingLocalBand.isEmpty else { return nil }
                candidates = missingLocalBand
            }
        }

        if let incomingSeconds = seconds(incoming["TIME_ON"] ?? incoming["TIME_OFF"] ?? "") {
            let timed = candidates.compactMap { candidate -> (Int, Int)? in
                guard let localSeconds = seconds(local[candidate]["TIME_ON"].isEmpty ? local[candidate]["TIME_OFF"] : local[candidate]["TIME_ON"]) else {
                    return nil
                }
                return (candidate, abs(localSeconds - incomingSeconds))
            }
            let nearby = timed.filter { $0.1 <= maximumTimeDifference }
            guard let minimum = nearby.map(\.1).min() else { return nil }
            candidates = nearby.filter { $0.1 == minimum }.map(\.0)
        }

        let incomingModes = modeTokens(incoming)
        if candidates.count > 1, !incomingModes.isEmpty {
            let modeMatches = candidates.filter { !modeTokens(local[$0].fields).isDisjoint(with: incomingModes) }
            if !modeMatches.isEmpty { candidates = modeMatches }
        }

        if candidates.count > 1,
           seconds(incoming["TIME_ON"] ?? incoming["TIME_OFF"] ?? "") == nil {
            let identities = Set(candidates.map { exactIdentity(local[$0].fields) })
            guard identities.count == 1 else { return nil }
        }

        return candidates.min { lhs, rhs in
            if local[lhs].index != local[rhs].index { return local[lhs].index < local[rhs].index }
            return lhs < rhs
        }
    }

    private static func set(_ field: String, to value: String, in record: inout QSORecordModel) -> Bool {
        guard record[field].uppercased() != value.uppercased() else { return false }
        record.fields[field] = value
        return true
    }

    private static func baseKey(_ fields: [String: String]) -> String {
        let call = clean(fields["CALL"] ?? "")
        let date = (fields["QSO_DATE"] ?? "").filter(\.isNumber)
        return "\(call)|\(date)"
    }

    private static func exactIdentity(_ fields: [String: String]) -> String {
        "\(baseKey(fields))|\(normalizeTime(fields["TIME_ON"] ?? fields["TIME_OFF"] ?? ""))|\(resolvedBand(fields))|\(modeTokens(fields).sorted().joined(separator: ","))"
    }

    private static func resolvedBand(_ fields: [String: String]) -> String {
        ADIFConversionFilter.resolvedBand(for: fields).uppercased()
    }

    private static func modeTokens(_ fields: [String: String]) -> Set<String> {
        var values = Set([fields["MODE"], fields["SUBMODE"], fields["APP_LOTW_MODE"]]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty })
        for value in Array(values) {
            if ["FT8", "FT4", "JS8"].contains(value) { values.insert("MFSK") }
            if ["USB", "LSB"].contains(value) { values.insert("SSB") }
            if value.hasPrefix("PSK") { values.insert("PSK") }
        }
        return values
    }

    private static func seconds(_ raw: String) -> Int? {
        let value = normalizeTime(raw)
        guard value.count == 6,
              let hour = Int(value.prefix(2)),
              let minute = Int(value.dropFirst(2).prefix(2)),
              let second = Int(value.suffix(2)),
              hour < 24, minute < 60, second < 60 else { return nil }
        return hour * 3_600 + minute * 60 + second
    }

    private static func confirmationDate(_ record: [String: String], provider: SyncSource) -> String? {
        let candidates: [String?]
        if provider == .lotw {
            candidates = [record["LOTW_QSLRDATE"], record["APP_LOTW_QSLRDATE"], record["QSLRDATE"]]
        } else {
            candidates = [record["APP_QRZLOG_QSLDATE"], record["QRZLOG_QSLRDATE"], record["APP_QRZLOG_QSLRDATE"], record["QSLRDATE"]]
        }
        return candidates.compactMap { value -> String? in
            let clean = (value ?? "").filter(\.isNumber)
            return clean.count >= 8 ? String(clean.prefix(8)) : nil
        }.first
    }

    private static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func date(_ raw: Substring) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        return formatter.date(from: String(raw))
    }

    private static func adifDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: date)
    }
}

extension AppState {
    func checkSelectedQSOConfirmation(id: UUID) async -> TargetedQSOConfirmationCheck {
        guard isOwnStationLogOpen, let profileID = activeStationProfileID,
              let record = qsoRecords.first(where: { $0.id == id }) else {
            let unavailable = TargetedProviderCheckState.unavailable("Open the station's own log and select a saved QSO.")
            return TargetedQSOConfirmationCheck(lotw: unavailable, qrz: unavailable)
        }
        guard CredentialVault.isVaultSessionUnlocked else {
            let unavailable = TargetedProviderCheckState.unavailable("Unlock the credential vault to check QRZ and LoTW.")
            return TargetedQSOConfirmationCheck(lotw: unavailable, qrz: unavailable)
        }
        guard !isSyncingAPI, !isUnifiedSyncRunning, !isAutoPi8LogbookSyncRunning else {
            let reason = isAutoPi8LogbookSyncRunning
                ? "The AutoPi8 Hub is updating the log. Try the confirmation check again when it finishes."
                : "Another confirmation sync is running. Try again when it finishes."
            let unavailable = TargetedProviderCheckState.unavailable(reason)
            return TargetedQSOConfirmationCheck(lotw: unavailable, qrz: unavailable)
        }
        isSyncingAPI = true
        defer { isSyncingAPI = false }
        let fields = record.fields
        let identity = QSOIdentity.exactKey(fields: fields)
        let revision = qsoRecordsRevision
        let username = UserDefaults.standard.string(forKey: "lotwUsername")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let password = CredentialVault.value(for: .lotwPassword)
        let apiKey = activeQRZAPIKey
        let ownCall = currentStationCallsign
        let agent = "YAAM-QSL-Hub"
        async let lotw: TargetedProviderCheckState = {
            guard !username.isEmpty, !password.isEmpty else {
                return .unavailable("Configure the LoTW username and password in Settings.")
            }
            do {
                return try await ConfirmationDownloadService.checkLoTW(
                    fields: fields, username: username, password: password, ownCallsign: ownCall, userAgent: agent
                )
            } catch { return .unavailable(error.localizedDescription) }
        }()
        async let qrz: TargetedProviderCheckState = {
            guard !apiKey.isEmpty else { return .unavailable("Add the QRZ Logbook API key to the active station profile.") }
            do { return try await ConfirmationDownloadService.checkQRZ(fields: fields, apiKey: apiKey, userAgent: agent) }
            catch { return .unavailable(error.localizedDescription) }
        }()
        let (lotwResult, qrzResult) = await (lotw, qrz)
        guard activeStationProfileID == profileID, isOwnStationLogOpen,
              let currentIndex = qsoRecords.firstIndex(where: { $0.id == id }),
              QSOIdentity.exactKey(fields: qsoRecords[currentIndex].fields) == identity else {
            let unavailable = TargetedProviderCheckState.unavailable("The active log or this QSO changed during the check. Run it again.")
            return TargetedQSOConfirmationCheck(lotw: unavailable, qrz: unavailable)
        }
        if qsoRecordsRevision != revision {
            // A concurrent unrelated edit is harmless; only merge into the still-identical row by id.
            appendLog("A QSO changed while targeted confirmation checks were running; the matching saved QSO was revalidated by ID.")
        }

        let confirmedLotw = (lotwResult == .confirmed) ? [fields] : []
        let confirmedQRZ = (qrzResult == .confirmed) ? [fields] : []
        let current = qsoRecords[currentIndex]
        var updated = current
        if !confirmedLotw.isEmpty || !confirmedQRZ.isEmpty {
            let merged = ConfirmationMergeEngine.merge(localRecords: [current], lotwRecords: confirmedLotw, qrzRecords: confirmedQRZ)
            updated = merged.records.first ?? current
        }
        // A live unconfirmed match still proves the QSO is present at the service. Persist the standard upload or
        // download marker without changing confirmation fields or inventing an upload date.
        if lotwResult == .uploadedPending { updated.fields["LOTW_QSL_SENT"] = "Y" }
        if qrzResult == .uploadedPending { updated.fields["QRZCOM_QSO_DOWNLOAD_STATUS"] = "Y" }
        if updated.fields != current.fields {
            var records = qsoRecords
            records[currentIndex] = updated
            qsoRecords = records
            let fieldsToShow = ["LOTW_QSL_RCVD", "LOTW_QSLRDATE", "LOTW_QSL_SENT", "QRZLOG_QSL_RCVD", "QSL_RCVD", "APP_QRZLOG_STATUS", "APP_QRZLOG_QSLDATE", "QRZCOM_QSO_DOWNLOAD_STATUS"]
            for key in fieldsToShow where updated.fields[key] != nil && !tableHeaders.contains(key) { tableHeaders.append(key) }
            if !confirmedLotw.isEmpty || !confirmedQRZ.isEmpty {
                rememberConfirmedRecords([updated])
                newlyConfirmedRecordIDs.insert(id)
            }
            autoSaveActiveWorkspace()
        }
        let displayFields = qsoRecords[currentIndex].fields
        var visibleLotw = lotwResult
        if lotwResult == .absent {
            if ["Y", "V"].contains(QSLUploadStatus.value(displayFields, "LOTW_QSL_RCVD")) {
                visibleLotw = .confirmed
            } else if QSLUploadStatus.isSent(displayFields, to: .lotw) {
                visibleLotw = .uploadedPending
            }
        }
        var visibleQRZ = qrzResult
        if qrzResult == .absent {
            if QSLUploadStatus.value(displayFields, "QRZLOG_QSL_RCVD") == "Y" ||
                ["C", "CONFIRMED"].contains(QSLUploadStatus.value(displayFields, "APP_QRZLOG_STATUS")) {
                visibleQRZ = .confirmed
            } else if QSLUploadStatus.isSent(displayFields, to: .qrz) {
                visibleQRZ = .uploadedPending
            }
        }
        appendLog("Live QSL check for \(QSOIdentity.clean(fields["CALL"] ?? "")): LoTW \(visibleLotw.statusDescription); QRZ \(visibleQRZ.statusDescription).")
        return TargetedQSOConfirmationCheck(lotw: visibleLotw, qrz: visibleQRZ)
    }

    /// Rechecks immediately before sending, then places exactly this QSO in the durable QSL queue. The queue's
    /// normal sent-mark guard is bypassed only for this verified-absent job and the normal privacy/TQSL transport
    /// path still handles the ADIF.
    @MainActor
    func resendSelectedQSOIfAbsent(id: UUID, provider: QSLProvider) async -> String {
        guard !isProcessingQSLQueue, !isUnifiedSyncRunning, !isSyncingAPI,
              !ZeroClickCloudUploadDaemon.shared.isUploading,
              !ZeroClickCloudUploadDaemon.shared.isFlushingQueue else {
            return "Another sync or upload is running. Try again when it finishes."
        }
        isSyncingAPI = true
        defer { isSyncingAPI = false }
        guard CredentialVault.isVaultSessionUnlocked, isOwnStationLogOpen,
              let profileID = activeStationProfileID,
              let record = qsoRecords.first(where: { $0.id == id }),
              UploadStationPolicy.matches(record.fields, stationCallsign: currentStationCallsign) else {
            return "Open the station's own log and unlock the credential vault before sending."
        }
        guard !QSLUploadStatus.isSent(record.fields, to: provider) else {
            return "YAAM already marks this QSO as present or uploaded at \(provider.title); no resend was sent. Check the account and QSO details if the live lookup disagrees."
        }
        let credentials = qslServiceCredentials(for: [provider])
        let configured = qslConfiguredProvidersForSync()
        guard configured.contains(provider) else { return "Configure \(provider.title) credentials and TQSL where required." }

        let latest: TargetedProviderCheckState
        do {
            if provider == .qrz {
                latest = try await ConfirmationDownloadService.checkQRZ(fields: record.fields, apiKey: credentials.qrzAPIKey, userAgent: "YAAM-QSL-Hub")
            } else {
                let ownCall = currentStationCallsign
                latest = try await ConfirmationDownloadService.checkLoTW(
                    fields: record.fields, username: credentials.lotwCallsign, password: credentials.lotwPassword,
                    ownCallsign: ownCall, userAgent: "YAAM-QSL-Hub"
                )
            }
        } catch { return "Could not safely verify absence: \(error.localizedDescription)" }
        guard latest == .absent else {
            if latest == .confirmed { return "Already confirmed at \(provider.title); no upload was sent." }
            if latest == .uploadedPending { return "Already present at \(provider.title), awaiting confirmation; no upload was sent." }
            if case .unavailable(let reason) = latest { return reason }
            return "The QSO is present at \(provider.title); no upload was sent."
        }
        guard activeStationProfileID == profileID, isOwnStationLogOpen,
              let current = qsoRecords.first(where: { $0.id == id }),
              QSOIdentity.exactKey(fields: current.fields) == QSOIdentity.exactKey(fields: record.fields) else {
            return "The active log or QSO changed during the check. Run the check again."
        }
        guard !isProcessingQSLQueue, !isUnifiedSyncRunning,
              !ZeroClickCloudUploadDaemon.shared.isUploading,
              !ZeroClickCloudUploadDaemon.shared.isFlushingQueue else {
            return "Another upload started during the check. No resend was queued; check again when it finishes."
        }
        guard let database = logbookDatabase else { return "The station log database is unavailable." }
        let key = QSLSyncAll.jobKey(id, provider)
        if qslQueueJobs.contains(where: { $0.stationProfileID == profileID && $0.qsoID == id && $0.provider == provider && $0.state == .uploading }) {
            return "This QSO is already uploading to \(provider.title)."
        }
        let now = Date()
        var job = qslQueueJobs.first(where: { $0.stationProfileID == profileID && $0.qsoID == id && $0.provider == provider }) ??
            QSLQueueJob(stationProfileID: profileID, qsoID: id, provider: provider, adif: "")
        job.adif = QSLUploadStatus.uploadADIF(current.fields, for: provider)
        job.state = .queued
        job.nextAttemptAt = nil
        job.message = "Verified absent; operator requested a one-QSO resend"
        job.updatedAt = now
        do {
            try database.saveQSLJob(job)
            qslQueueJobs = try database.loadQSLJobs(profileID: profileID)
        } catch { return "Could not save the upload job: \(error.localizedDescription)" }
        _ = await processQSLQueue(providers: [provider], qsoIDs: [id], countAlreadyThere: false, verifiedAbsentKeys: [key])
        return qslQueueJobs.first(where: { $0.stationProfileID == profileID && $0.qsoID == id && $0.provider == provider })?.message ?? qslHubStatus
    }

    func syncConfirmations(
        forceFullSync: Bool = false,
        sources: Set<SyncSource> = [.lotw, .qrz],
        showCompletionAlert: Bool = true,
        completion: ((ConfirmationSyncSummary) -> Void)? = nil
    ) {
        guard !qsoRecords.isEmpty else {
            appendLog("Confirmation sync needs a loaded logbook.")
            completion?(ConfirmationSyncSummary())
            return
        }
        guard !isSyncingAPI, !isAutoPi8LogbookSyncRunning else {
            appendLog("Confirmation sync is already running.")
            if showCompletionAlert {
                if isAutoPi8LogbookSyncRunning {
                    alertTitle = "Log Sync In Progress"
                    alertMessage = "The AutoPi8 Hub is updating the log. Try confirmation sync again when it finishes."
                } else {
                    alertTitle = "Confirmation Sync In Progress"
                    alertMessage = "The current LoTW/QRZ sync is still running. Its result will appear as soon as it finishes."
                }
                showAlert = true
            }
            completion?(ConfirmationSyncSummary())
            return
        }
        guard !isLoading else {
            appendLog("Confirmation sync is waiting for the current log import to finish.")
            if showCompletionAlert {
                alertTitle = "Log Operation In Progress"
                alertMessage = "Finish the current import before syncing LoTW and QRZ confirmations. This prevents a newer log snapshot from being overwritten."
                showAlert = true
            }
            completion?(ConfirmationSyncSummary())
            return
        }
        guard let profileID = activeStationProfileID else {
            if showCompletionAlert {
                alertTitle = "Station Required"
                alertMessage = "Choose an active station profile before syncing confirmations."
                showAlert = true
            }
            completion?(ConfirmationSyncSummary())
            return
        }

        let lotwUsername = UserDefaults.standard.string(forKey: "lotwUsername")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lotwPassword = CredentialVault.value(for: .lotwPassword)
        let qrzAPIKey = activeQRZAPIKey
        let requestedLoTW = sources.contains(.lotw)
        let requestedQRZ = sources.contains(.qrz)
        let syncLoTW = requestedLoTW && !lotwUsername.isEmpty && !lotwPassword.isEmpty
        let syncQRZ = requestedQRZ && !qrzAPIKey.isEmpty

        guard syncLoTW || syncQRZ else {
            if showCompletionAlert {
                alertTitle = "Credentials Required"
                alertMessage = "Configure LoTW or QRZ Logbook credentials for the selected source in Settings."
                showAlert = true
                playActivitySound(.failure)
            } else {
                appendLog("Confirmation sync skipped: neither LoTW credentials nor QRZ Logbook API Key are configured in Settings.")
            }
            completion?(ConfirmationSyncSummary())
            return
        }

        let confirmationHeaders = [
            "LOTW_QSL_RCVD", "LOTW_QSLRDATE", "QRZLOG_QSL_RCVD",
            "APP_QRZLOG_QSLDATE", "APP_QRZLOG_STATUS", "QSL_RCVD"
        ]
        let missingConfirmationHeaders = confirmationHeaders.filter { !tableHeaders.contains($0) }
        if !missingConfirmationHeaders.isEmpty {
            tableHeaders.append(contentsOf: missingConfirmationHeaders)
        }

        let lotwCheckpoint = ConfirmationSyncCheckpointStore.load(profileID: profileID, source: .lotw)
        let qrzCheckpoint = ConfirmationSyncCheckpointStore.load(profileID: profileID, source: .qrz)
        let fullLoTW = forceFullSync || !lotwCheckpoint.baselineCompleted
        let fullQRZ = forceFullSync || !qrzCheckpoint.baselineCompleted
        let lotwCursor = fullLoTW ? nil : ConfirmationSyncPolicy.replayLoTWCursor(lotwCheckpoint.lotwCursor)
        let qrzModifiedSince = fullQRZ ? nil : ConfirmationSyncPolicy.replayDate(qrzCheckpoint.lastSuccess)
        let ownCallsign = currentStationCallsign
        let userAgent = "YAAM-macOS/\(currentVersion)"
        let syncStartedAt = Date()

        if requestedLoTW, !syncLoTW {
            appendLog("LoTW confirmation sync skipped: add the LoTW username and password in Settings.")
        }
        if requestedQRZ, !syncQRZ {
            appendLog("QRZ confirmation sync skipped: add the QRZ Logbook API key to the active station profile.")
        }

        isSyncingAPI = true
        if syncLoTW {
            beginSyncStatus(.lotw, detail: fullLoTW ? "Building the full LoTW confirmation baseline..." : "Downloading new LoTW confirmations...")
        }
        if syncQRZ {
            beginSyncStatus(.qrz, detail: fullQRZ ? "Building the full QRZ confirmation baseline..." : "Downloading new QRZ confirmations...")
        }
        let scope = forceFullSync || fullLoTW || fullQRZ ? "full baseline" : "incremental"
        appendLog("Starting \(scope) confirmation sync for \(currentStationCallsign).")

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSyncingAPI = false }
            async let lotwAttempt = ConfirmationDownloadService.attemptLoTW(
                enabled: syncLoTW,
                username: lotwUsername,
                password: lotwPassword,
                cursor: lotwCursor,
                ownCallsign: ownCallsign,
                userAgent: userAgent
            )
            async let qrzAttempt = ConfirmationDownloadService.attemptQRZ(
                enabled: syncQRZ,
                apiKey: qrzAPIKey,
                modifiedSince: qrzModifiedSince,
                knownConfirmedCount: qrzCheckpoint.qrzConfirmedCount,
                userAgent: userAgent
            )
            let (lotw, qrz) = await (lotwAttempt, qrzAttempt)

            guard self.activeStationProfileID == profileID else {
                let message = "Confirmation sync stopped because the active station changed."
                if syncLoTW {
                    self.finishSyncStatus(.lotw, state: .failure, detail: message, changed: 0)
                }
                if syncQRZ {
                    self.finishSyncStatus(.qrz, state: .failure, detail: message, changed: 0)
                }
                self.appendLog(message)
                completion?(ConfirmationSyncSummary())
                return
            }

            var stableMergeResult: ConfirmationMergeResult?
            for attempt in 1...3 {
                let startingRevision = self.qsoRecordsRevision
                let recordsToMerge = self.qsoRecords
                let candidate = await Task.detached(priority: .userInitiated) {
                    ConfirmationMergeEngine.merge(
                        localRecords: recordsToMerge,
                        lotwRecords: lotw.outcome?.records ?? [],
                        qrzRecords: qrz.outcome?.records ?? []
                    )
                }.value

                guard self.activeStationProfileID == profileID else {
                    let message = "Confirmation sync stopped because the active station changed."
                    if syncLoTW { self.finishSyncStatus(.lotw, state: .failure, detail: message, changed: 0) }
                    if syncQRZ { self.finishSyncStatus(.qrz, state: .failure, detail: message, changed: 0) }
                    self.appendLog(message)
                    completion?(ConfirmationSyncSummary())
                    return
                }
                if self.qsoRecordsRevision == startingRevision {
                    stableMergeResult = candidate
                    break
                }
                if attempt < 3 { await Task.yield() }
            }

            guard let mergeResult = stableMergeResult else {
                let message = "The log changed while confirmations were being merged. YAAM kept the newer contacts; run Sync QSLs again."
                if syncLoTW { self.finishSyncStatus(.lotw, state: .failure, detail: message, changed: 0) }
                if syncQRZ { self.finishSyncStatus(.qrz, state: .failure, detail: message, changed: 0) }
                self.appendLog(message)
                completion?(ConfirmationSyncSummary())
                return
            }

            let lotwFetched = lotw.outcome?.records.count ?? 0
            let qrzFetched = qrz.outcome?.records.count ?? 0
            let lotwReported = lotw.outcome?.reportedCount ?? lotwFetched
            let qrzReported = qrz.outcome?.reportedCount ?? qrzFetched

            var importedConfirmedRecords = 0
            let hasMergeChanges = !mergeResult.changedRecordIDs.isEmpty
                || !mergeResult.fieldOnlyRecordIDs.isEmpty
                || !mergeResult.lotwUnmatchedRecords.isEmpty
                || !mergeResult.qrzUnmatchedRecords.isEmpty
            if hasMergeChanges {
                self.qsoRecords = self.excludingSelfContacts(mergeResult.records)
                let changedRecords = mergeResult.records.filter { mergeResult.changedRecordIDs.contains($0.id) }
                self.rememberConfirmedRecords(changedRecords)
                self.newlyConfirmedRecordIDs.formUnion(mergeResult.changedRecordIDs)
                importedConfirmedRecords = self.importRemoteConfirmationRecords(
                    lotw: lotw.errorMessage == nil ? mergeResult.lotwUnmatchedRecords : [],
                    qrz: qrz.errorMessage == nil ? mergeResult.qrzUnmatchedRecords : []
                )
            }

            let persistenceError = hasMergeChanges
                ? await self.persistConfirmationSyncSnapshot(profileID: profileID)
                : nil
            if hasMergeChanges, persistenceError == nil {
                self.refreshAwardProgress()
                self.updateMobileCompanionSnapshot()
            }

            let lotwFailed = syncLoTW && (lotw.errorMessage != nil || (lotw.outcome != nil && persistenceError != nil))
            let qrzFailed = syncQRZ && (qrz.errorMessage != nil || (qrz.outcome != nil && persistenceError != nil))
            let completedAt = Date()

            if let outcome = lotw.outcome, persistenceError == nil {
                var checkpoint = lotwCheckpoint
                checkpoint.baselineCompleted = true
                checkpoint.lastSuccess = syncStartedAt
                checkpoint.lotwCursor = outcome.nextCursor ?? Self.lotwFallbackCursor(syncStartedAt)
                ConfirmationSyncCheckpointStore.save(checkpoint, profileID: profileID, source: .lotw)
                UserDefaults.standard.set(completedAt, forKey: "lastLoTWSyncDate")
                self.appendLog(outcome.detail)
            } else if let message = lotw.errorMessage {
                self.appendLog("LoTW confirmation sync failed: \(message)")
            }

            if let outcome = qrz.outcome, persistenceError == nil {
                var checkpoint = qrzCheckpoint
                checkpoint.baselineCompleted = true
                checkpoint.lastSuccess = syncStartedAt
                if let confirmedCount = outcome.accountConfirmedCount {
                    checkpoint.qrzConfirmedCount = confirmedCount
                }
                ConfirmationSyncCheckpointStore.save(checkpoint, profileID: profileID, source: .qrz)
                UserDefaults.standard.set(completedAt, forKey: "lastQRZSyncDate")
                self.appendLog(outcome.detail)
            } else if let message = qrz.errorMessage {
                self.appendLog("QRZ confirmation sync failed: \(message)")
            }
            if let persistenceError {
                self.appendLog("Confirmation sync was downloaded but not checkpointed because the local save failed: \(persistenceError)")
            }

            let lotwMessage = lotwFailed
                ? (lotw.errorMessage ?? persistenceError ?? "LoTW synchronization failed")
                : "\(lotwFetched) downloaded, \(mergeResult.lotwMatched) matched, \(mergeResult.lotwUnmatched) unmatched, \(mergeResult.lotwChanged) updated"
            let qrzMessage = qrzFailed
                ? (qrz.errorMessage ?? persistenceError ?? "QRZ synchronization failed")
                : "\(qrzFetched) downloaded, \(mergeResult.qrzMatched) matched, \(mergeResult.qrzUnmatched) unmatched, \(mergeResult.qrzChanged) updated"

            if syncLoTW {
                self.finishSyncStatus(
                    .lotw,
                    state: lotwFailed ? .failure : .success,
                    detail: lotwMessage,
                    changed: mergeResult.lotwChanged
                )
            }
            if syncQRZ {
                self.finishSyncStatus(
                    .qrz,
                    state: qrzFailed ? .failure : .success,
                    detail: qrzMessage,
                    changed: mergeResult.qrzChanged
                )
            }

            let summary = ConfirmationSyncSummary(
                lotwFetched: lotwFetched,
                qrzFetched: qrzFetched,
                lotwReported: lotwReported,
                qrzReported: qrzReported,
                lotwMatched: mergeResult.lotwMatched,
                qrzMatched: mergeResult.qrzMatched,
                lotwUnmatched: mergeResult.lotwUnmatched,
                qrzUnmatched: mergeResult.qrzUnmatched,
                lotwChanged: mergeResult.lotwChanged,
                qrzChanged: mergeResult.qrzChanged,
                lotwMessage: lotwMessage,
                qrzMessage: qrzMessage,
                lotwFailed: lotwFailed,
                qrzFailed: qrzFailed
            )
            self.updateConfirmationReconciliation(with: summary)

            if showCompletionAlert {
                self.alertTitle = lotwFailed || qrzFailed
                    ? "Confirmation Sync Incomplete"
                    : (summary.changed > 0 ? "Confirmations Updated" : "Confirmations Up to Date")
                var reportLines: [String] = []
                if syncLoTW {
                    reportLines.append(lotwFailed
                        ? "LoTW: \(lotwMessage)"
                        : "LoTW: \(lotwFetched.formatted()) downloaded, \(mergeResult.lotwMatched.formatted()) matched, \(mergeResult.lotwUnmatched.formatted()) unmatched, \(mergeResult.lotwChanged.formatted()) updated.")
                } else if requestedLoTW {
                    reportLines.append("LoTW: skipped because its username or password is missing in Settings.")
                }
                if syncQRZ {
                    reportLines.append(qrzFailed
                        ? "QRZ: \(qrzMessage)"
                        : "QRZ: \(qrzFetched.formatted()) downloaded, \(mergeResult.qrzMatched.formatted()) matched, \(mergeResult.qrzUnmatched.formatted()) unmatched, \(mergeResult.qrzChanged.formatted()) updated.")
                } else if requestedQRZ {
                    reportLines.append("QRZ: skipped because the active station has no QRZ Logbook API key.")
                }
                if !lotwFailed, !qrzFailed, summary.unmatched > 0 {
                    reportLines.append("\(importedConfirmedRecords.formatted()) confirmed QSO(s) absent from the local log were added and marked with their cloud source. Remaining unmatched records belong to another station log or do not contain enough QSO detail to import safely.")
                }
                self.alertMessage = reportLines.joined(separator: "\n")
                self.showAlert = true
            }
            self.appendLog("Confirmation sync finished: \(summary.matched) of \(summary.fetched) cloud record(s) matched; \(summary.changed) local QSO row(s) updated; \(importedConfirmedRecords) confirmed cloud QSO(s) added; \(summary.unmatched) unmatched.")
            self.playActivitySound(lotwFailed || qrzFailed ? .failure : .success)
            completion?(summary)
        }
    }

    private static func lotwFallbackCursor(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private func persistConfirmationSyncSnapshot(profileID: UUID) async -> String? {
        if isMasterMode {
            guard let database = logbookDatabase else {
                return YAAMPersistenceError.databaseUnavailable.localizedDescription
            }
            guard loadedWorkspaceProfileID == profileID else {
                return YAAMPersistenceError.workspaceNotLoaded.localizedDescription
            }
            let headers = tableHeaders
            let records = qsoRecords.map { PersistedQSO(id: $0.id, index: $0.index, fields: $0.fields) }
            return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                workspaceSaveQueue.async {
                    do {
                        try database.saveWorkspace(
                            profileID: profileID,
                            headers: headers,
                            records: records,
                            replaceMissingRecords: false
                        )
                        try database.recordAudit(
                            action: "confirmation-sync-saved",
                            detail: "Saved \(records.count) QSOs after confirmation merge",
                            profileID: profileID
                        )
                        continuation.resume(returning: nil)
                    } catch {
                        continuation.resume(returning: error.localizedDescription)
                    }
                }
            }
        }

        guard let url = loadedFileURL else { return nil }
        let records = qsoRecords.map(\.fields)
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            workspaceSaveQueue.async {
                do {
                    let output = generateADIF(originalContent: "", records: records)
                    try output.write(to: url, atomically: true, encoding: .utf8)
                    continuation.resume(returning: nil)
                } catch {
                    continuation.resume(returning: error.localizedDescription)
                }
            }
        }
    }

    /// Preserves a valid remote confirmation when the corresponding local QSO is absent.
    /// Only call/date records are imported; incomplete responses remain visible as unmatched.
    private func importRemoteConfirmationRecords(
        lotw: [[String: String]],
        qrz: [[String: String]]
    ) -> Int {
        var added = 0
        var workingRecords = qsoRecords
        var addedRecords: [QSORecordModel] = []
        var knownIdentities = Set(workingRecords.map(remoteConfirmationIdentity))

        for (source, records) in [(SyncSource.lotw, lotw), (.qrz, qrz)] {
            for record in records {
                var fields = stationTaggedFields(record)
                let call = fields["CALL"]?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
                let date = (fields["QSO_DATE"] ?? "").filter(\.isNumber)
                guard !call.isEmpty, date.count == 8 else { continue }

                fields["QSL_RCVD"] = "Y"
                fields["APP_YAAM_REMOTE_CONFIRMATION_IMPORTED"] = source.rawValue.uppercased()
                switch source {
                case .lotw:
                    fields["LOTW_QSL_RCVD"] = "Y"
                case .qrz:
                    fields["QRZLOG_QSL_RCVD"] = "Y"
                    fields["APP_QRZLOG_STATUS"] = "C"
                    fields["QRZCOM_QSO_DOWNLOAD_STATUS"] = "Y"
                default:
                    break
                }

                let identity = remoteConfirmationIdentity(fields)
                guard !knownIdentities.contains(identity) else { continue }
                let model = QSORecordModel(index: workingRecords.count + 1, fields: fields)
                workingRecords.append(model)
                addedRecords.append(model)
                knownIdentities.insert(identity)
                added += 1
            }
        }

        if added > 0 {
            qsoRecords = excludingSelfContacts(workingRecords)
            let remoteHeaders = ["LOTW_QSL_RCVD", "QRZLOG_QSL_RCVD", "QSL_RCVD", "APP_YAAM_REMOTE_CONFIRMATION_IMPORTED",
                                 "QRZCOM_QSO_DOWNLOAD_STATUS"]
            let missingHeaders = remoteHeaders.filter { !tableHeaders.contains($0) }
            if !missingHeaders.isEmpty {
                tableHeaders.append(contentsOf: missingHeaders)
            }
            rememberConfirmedRecords(addedRecords)
            newlyConfirmedRecordIDs.formUnion(addedRecords.map(\.id))
        }
        return added
    }

    private func remoteConfirmationIdentity(_ record: QSORecordModel) -> String {
        remoteConfirmationIdentity(record.fields)
    }

    private func remoteConfirmationIdentity(_ fields: [String: String]) -> String {
        QSOIdentity.exactKey(fields: fields)
    }
}
