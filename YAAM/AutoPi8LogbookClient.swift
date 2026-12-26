import Foundation

nonisolated struct AutoPi8ChangeBatch: Sendable {
    let adif: Data
    let nextCursor: String?
    let changeCount: Int
    let pageCount: Int
}

/// Read-only client for the journal-backed AutoPi8 API. Credentials are supplied by
/// the caller from CredentialVault and are never persisted by this type.
nonisolated enum AutoPi8LogbookClient {
    static func fetchChanges(baseURL rawBaseURL: String, token: String, cursor: String?) async throws -> AutoPi8ChangeBatch {
        let baseText = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: baseText), baseURL.scheme?.lowercased() == "https", baseURL.host != nil,
              !baseURL.absoluteString.contains("?") else { throw AutoPi8LogbookError.invalidServerURL }
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AutoPi8LogbookError.missingToken }

        var nextCursor = cursor
        var pageCount = 0
        var records: [String] = []
        repeat {
            var components = URLComponents(url: baseURL.appending(path: "api/v1/qsos/changes"), resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "limit", value: "500")]
            if let nextCursor, !nextCursor.isEmpty { components?.queryItems?.append(URLQueryItem(name: "cursor", value: nextCursor)) }
            guard let url = components?.url else { throw AutoPi8LogbookError.invalidServerURL }
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url?.scheme?.lowercased() == "https",
                  http.url?.host?.caseInsensitiveCompare(baseURL.host ?? "") == .orderedSame else { throw AutoPi8LogbookError.invalidResponse }
            guard http.statusCode == 200 else {
                if http.statusCode == 401 || http.statusCode == 403 { throw AutoPi8LogbookError.sessionRejected }
                throw AutoPi8LogbookError.serverRejected(http.statusCode)
            }
            let page: APIPage
            do { page = try JSONDecoder().decode(APIPage.self, from: data) }
            catch { throw AutoPi8LogbookError.invalidResponse }
            for item in page.qsos {
                switch item.changeType.lowercased() {
                case "delete": continue // Existing YAAM merge path does not apply remote tombstones.
                case "create", "update":
                    guard let line = item.adifRecord else { throw AutoPi8LogbookError.invalidRecord(item.id) }
                    records.append(line)
                default: throw AutoPi8LogbookError.invalidRecord(item.id)
                }
            }
            nextCursor = page.nextCursor ?? nextCursor
            pageCount += 1
            guard pageCount < 1000 else { throw AutoPi8LogbookError.tooManyPages }
            if !page.hasMore { break }
        } while true
        let adif = "<ADIF_VER:5>3.1.4<EOH>\r\n" + records.joined()
        return AutoPi8ChangeBatch(adif: Data(adif.utf8), nextCursor: nextCursor, changeCount: records.count, pageCount: pageCount)
    }

    private struct APIPage: Decodable {
        let qsos: [APIChange]; let nextCursor: String?; let hasMore: Bool
        enum CodingKeys: String, CodingKey { case qsos, nextCursor = "next_cursor", hasMore = "has_more" }
    }
    private struct APIChange: Decodable {
        let id: Int; let changeType: String; let stationCall: String?; let callsign: String?; let grid: String?
        let band: String?; let freqHz: Double?; let mode: String?; let rstSent: String?; let rstRcvd: String?
        let utcDate: String?; let utcTime: String?; let txPowerWatts: Double?; let qslStatus: QSLStatus?
        enum CodingKeys: String, CodingKey {
            case id, changeType = "change_type", stationCall = "station_call", callsign, grid, band
            case freqHz = "freq_hz", mode, rstSent = "rst_sent", rstRcvd = "rst_rcvd"
            case utcDate = "utc_date", utcTime = "utc_time", txPowerWatts = "tx_power_watts", qslStatus = "qsl_status"
        }
        struct QSLStatus: Decodable { let confirmed: Confirmed?; struct Confirmed: Decodable { let lotw: Bool?; let qrz: Bool?; let clublog: Bool? } }
        var adifRecord: String? {
            guard let callsign, let band, let mode, let utcDate, utcDate.count == 8,
                  let utcTime, utcTime.count >= 4 else { return nil }
            var fields: [(String, String)] = [("CALL", callsign), ("BAND", band), ("MODE", mode),
                ("QSO_DATE", utcDate), ("TIME_ON", String(utcTime.prefix(6)))]
            if let stationCall { fields.append(("STATION_CALLSIGN", stationCall)) }
            if let grid { fields.append(("GRIDSQUARE", grid)) }
            if let freqHz { fields.append(("FREQ", String(format: "%.6f", freqHz / 1_000_000))) }
            if let rstSent { fields.append(("RST_SENT", rstSent)) }; if let rstRcvd { fields.append(("RST_RCVD", rstRcvd)) }
            if let txPowerWatts { fields.append(("TX_PWR", String(txPowerWatts))) }
            if let confirmed = qslStatus?.confirmed {
                if let value = confirmed.lotw { fields.append(("LOTW_QSL_RCVD", value ? "Y" : "N")) }
                if confirmed.qrz == true || confirmed.clublog == true { fields.append(("QSL_RCVD", "Y")) }
            }
            return fields.map { "<\($0.0):\($0.1.utf8.count)>\($0.1)" }.joined() + "<EOR>\r\n"
        }
    }
}

nonisolated enum AutoPi8LogbookError: LocalizedError {
    case invalidServerURL, missingToken, sessionRejected, invalidResponse, serverRejected(Int), invalidRecord(Int), tooManyPages
    var errorDescription: String? {
        switch self {
        case .invalidServerURL: return "Enter a valid HTTPS AutoPi8 Hub URL."
        case .missingToken: return "Save an AutoPi8 read-only API token in Settings."
        case .sessionRejected: return "AutoPi8 rejected the API token. Check that it is active and has qsos:read access."
        case .invalidResponse: return "AutoPi8 returned an invalid sync response."
        case .serverRejected(let status): return "AutoPi8 changes request failed with HTTP \(status)."
        case .invalidRecord(let id): return "AutoPi8 returned an invalid QSO record (ID \(id)); the sync cursor was not advanced."
        case .tooManyPages: return "AutoPi8 returned too many pages; the sync cursor was not advanced."
        }
    }
}
