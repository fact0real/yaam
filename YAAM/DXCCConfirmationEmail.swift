import Foundation

nonisolated enum DXCCConfirmationEmail {
    static let templateName = "DXCC Confirmation Follow-up"
    static let historyKind = "DXCC Confirmation Follow-up"

    static func message(
        callsign: String,
        greeting: String,
        station: String,
        qsos: [QSORecordModel],
        coverage: [CountryBandCoverage],
        includesWeeklyFollowUp: Bool
    ) -> (subject: String, body: String) {
        let countries = Dictionary(grouping: qsos) { ConfirmationOpportunityIndex.normalizedCountry(for: $0) }
        let qsoDetails = countries.keys.sorted().map { country -> String in
            let countryTitle = country.isEmpty ? "DXCC entity not identified" : country
            let lines = (countries[country] ?? []).sorted {
                ($0["QSO_DATE"] + $0["TIME_ON"]) < ($1["QSO_DATE"] + $1["TIME_ON"])
            }.map { qso in
                let date = qso["QSO_DATE"]
                let time = qso["TIME_ON"]
                let parts = [
                    date.isEmpty ? nil : date,
                    time.isEmpty ? nil : "\(time) UTC",
                    qso["BAND"].isEmpty ? nil : qso["BAND"],
                    qso["MODE"].isEmpty ? nil : qso["MODE"]
                ].compactMap { $0 }
                return "• " + parts.joined(separator: " · ")
            }.joined(separator: "\n")
            return "\(countryTitle):\n\(lines)"
        }.joined(separator: "\n")
        let skedParagraphs = countries.keys.sorted().compactMap { country -> String? in
            guard let countryCoverage = coverage.first(where: { $0.country == country }) else { return nil }
            let neededBands = countryCoverage.bands.filter { $0.state == .needed }.map(\.band)
            guard !neededBands.isEmpty else { return nil }
            let countryTitle = country.isEmpty ? "this entity" : country
            return "After these QSOs are confirmed, I would also be glad to arrange a sked with you on \(neededBands.joined(separator: ", ")) for \(countryTitle). I have not yet worked this country on those bands and would enjoy making more contacts with you."
        }
        let skedParagraph = skedParagraphs.isEmpty ? "" : "\n\n" + skedParagraphs.joined(separator: "\n\n")
        let qsoText = qsos.count == 1 ? "our QSO" : "our QSOs"

        let followUpParagraph = includesWeeklyFollowUp
            ? "While these contacts remain unconfirmed, I will send a brief, friendly follow-up once a week."
            : "This confirmation matters to me for my DXCC award, and I would be grateful for your help when convenient."
        return (
            "DXCC confirmation request · \(callsign) · \(station)",
            """
            Hello \(greeting),

            I hope you are doing well. Thank you again for \(qsoText). These contacts are important to me for my DXCC award. When convenient, would you please check your log and confirm the contacts below through LoTW or QRZ?

            QSO details:
            \(qsoDetails)
            \(skedParagraph)

            \(followUpParagraph) If you have checked your logs and are sure you do not have this contact recorded, please let me know; I will remove the QSO from my logbook.

            Thank you for your time and for the contact. I hope we can meet on the air again.

            Warm 73,
            \(station)
            """
        )
    }
}

private struct DXCCConfirmationFollowUp: Codable, Identifiable {
    var id: String { "\(profileID.uuidString)|\(callsign)" }
    let profileID: UUID
    let callsign: String
    var email: String
    var qsoKeys: [String]
    var station: String
    var subject: String
    var body: String
    var nextAttemptAt: Date
}

@MainActor
enum DXCCConfirmationFollowUpScheduler {
    private static let storageKey = "dxccConfirmationFollowUps_v1"
    private static var timer: Timer?
    private static var isRefreshingConfirmations = false
    private static var sendingIDs = Set<String>()

    static func start(appState: AppState) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak appState] _ in
            DispatchQueue.main.async {
                guard let appState else { return }
                processDueFollowUps(appState: appState)
            }
        }
        processDueFollowUps(appState: appState)
    }

    static func schedule(
        profileID: UUID?, callsign: String, email: String, station: String, qsos: [QSORecordModel],
        subject: String, body: String, nextAttemptAt: Date = Date().addingTimeInterval(7 * 24 * 60 * 60)
    ) {
        guard let profileID else { return }
        var items = load()
        let normalizedCall = callsign.uppercased()
        let keys = Array(Set(qsos.filter { !$0.isConfirmed }
            .map { QSOIdentity.exactKey(fields: $0.fields) }.filter { !$0.isEmpty })).sorted()
        guard !keys.isEmpty else { return }
        if let index = items.firstIndex(where: { $0.profileID == profileID && $0.callsign == normalizedCall }) {
            items[index].email = email
            items[index].station = station
            items[index].qsoKeys = Array(Set(items[index].qsoKeys).union(keys)).sorted()
            items[index].subject = subject
            items[index].body = body
            items[index].nextAttemptAt = nextAttemptAt
        } else {
            items.append(DXCCConfirmationFollowUp(
                profileID: profileID, callsign: normalizedCall, email: email,
                qsoKeys: keys, station: station, subject: subject, body: body, nextAttemptAt: nextAttemptAt
            ))
        }
        save(items)
    }

    static func hasSchedule(profileID: UUID?, qsos: [QSORecordModel]) -> Bool {
        guard let profileID else { return false }
        let keys = Set(qsos.map { QSOIdentity.exactKey(fields: $0.fields) }.filter { !$0.isEmpty })
        return load().contains { $0.profileID == profileID && !$0.qsoKeys.filter(keys.contains).isEmpty }
    }

    static func cancel(profileID: UUID?, qsos: [QSORecordModel]) {
        guard let profileID else { return }
        let keys = Set(qsos.map { QSOIdentity.exactKey(fields: $0.fields) }.filter { !$0.isEmpty })
        save(load().filter { $0.profileID != profileID || $0.qsoKeys.filter(keys.contains).isEmpty })
    }

    private static func processDueFollowUps(appState: AppState) {
        guard !appState.isLoading, !appState.qsoRecords.isEmpty else { return }
        let profileID = appState.activeStationProfileID
        let confirmedEntities = confirmedDXCCEntities(in: appState.qsoRecords)
        let items = load().compactMap { item -> DXCCConfirmationFollowUp? in
            guard item.profileID == profileID else { return item }
            let unresolvedKeys = item.qsoKeys.filter { key in
                appState.qsoRecords.contains { record in
                    let entity = ConfirmationOpportunityIndex.normalizedCountry(for: record)
                    return QSOIdentity.exactKey(fields: record.fields) == key
                        && !record.isConfirmed
                        && !entity.isEmpty
                        && !confirmedEntities.contains(entity)
                }
            }
            guard !unresolvedKeys.isEmpty else { return nil }
            var updated = item
            updated.qsoKeys = unresolvedKeys
            return updated
        }
        save(items)

        let due = items.filter { $0.profileID == profileID && $0.nextAttemptAt <= Date() && !sendingIDs.contains($0.id) }
        guard !due.isEmpty, !isRefreshingConfirmations else { return }
        guard !appState.isSyncingAPI else { return }

        isRefreshingConfirmations = true
        appState.syncConfirmations(showCompletionAlert: false) { result in
            isRefreshingConfirmations = false
            guard result.fetched > 0, !result.lotwFailed, !result.qrzFailed else {
                deferRetry(due)
                appState.appendLog("DXCC follow-up paused because LoTW/QRZ confirmation status could not be refreshed. It will retry in one hour.")
                return
            }
            sendDue(due, appState: appState)
        }
    }

    private static func deferRetry(_ items: [DXCCConfirmationFollowUp]) {
        var current = load()
        for item in items {
            guard let index = current.firstIndex(where: { $0.id == item.id }) else { continue }
            current[index].nextAttemptAt = Date().addingTimeInterval(60 * 60)
        }
        save(current)
    }

    private static func sendDue(_ items: [DXCCConfirmationFollowUp], appState: AppState) {
        let confirmedEntities = confirmedDXCCEntities(in: appState.qsoRecords)
        for item in items {
            let qsos = appState.qsoRecords.filter {
                let entity = ConfirmationOpportunityIndex.normalizedCountry(for: $0)
                return item.qsoKeys.contains(QSOIdentity.exactKey(fields: $0.fields))
                    && !$0.isConfirmed
                    && !entity.isEmpty
                    && !confirmedEntities.contains(entity)
            }
            guard !qsos.isEmpty, item.profileID == appState.activeStationProfileID else {
                remove(item)
                continue
            }
            guard !sendingIDs.contains(item.id) else { continue }
            sendingIDs.insert(item.id)
            let message = DXCCConfirmationEmail.message(
                callsign: item.callsign,
                greeting: appState.resolveFirstName(for: item.callsign, explicitName: qsos.first?["NAME"]),
                station: item.station,
                qsos: qsos,
                coverage: appState.confirmationOpportunityIndex.countryBandCoverage,
                includesWeeklyFollowUp: true
            )
            var updated = load()
            if let index = updated.firstIndex(where: { $0.id == item.id }) {
                updated[index].subject = message.subject
                updated[index].body = message.body
                updated[index].qsoKeys = qsos.map { QSOIdentity.exactKey(fields: $0.fields) }
                save(updated)
            }
            appState.sendEmail(
                to: item.email, subject: message.subject, body: message.body,
                callsign: item.callsign, historyKind: DXCCConfirmationEmail.historyKind,
                playSound: false
            ) { success, result in
                sendingIDs.remove(item.id)
                var current = load()
                guard let index = current.firstIndex(where: { $0.id == item.id }) else { return }
                current[index].nextAttemptAt = Date().addingTimeInterval(success ? 7 * 24 * 60 * 60 : 24 * 60 * 60)
                save(current)
                appState.appendLog(success
                    ? "DXCC follow-up email sent to \(item.callsign); next attempt is scheduled in one week."
                    : "DXCC follow-up to \(item.callsign) failed and will retry tomorrow: \(result)")
            }
        }
    }

    private static func remove(_ item: DXCCConfirmationFollowUp) {
        save(load().filter { $0.id != item.id })
    }

    private static func confirmedDXCCEntities(in records: [QSORecordModel]) -> Set<String> {
        Set(records.lazy
            .filter(\.isConfirmed)
            .map { ConfirmationOpportunityIndex.normalizedCountry(for: $0) }
            .filter { !$0.isEmpty })
    }

    private static func load() -> [DXCCConfirmationFollowUp] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let items = try? JSONDecoder().decode([DXCCConfirmationFollowUp].self, from: data) else { return [] }
        return items
    }

    private static func save(_ items: [DXCCConfirmationFollowUp]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
