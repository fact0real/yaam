import Foundation

@MainActor
enum QRZIncomingRequestGate {
    private(set) static var isProcessing = false
    static func begin() -> Bool {
        guard !isProcessing else { return false }
        isProcessing = true
        return true
    }
    static func end() { isProcessing = false }
}

extension AppState {
    /// Shared by the operator's batch action and the unattended refresh.
    func processCurrentQRZIncomingRequest(_ request: QRZIncomingConfirmation) async -> String {
        guard QRZIncomingRequestGate.begin() else { return "QRZ check unavailable. Another contact is being checked." }
        defer { QRZIncomingRequestGate.end() }
        guard qrzIncomingArchive.isCurrentlyReturned(request), let profileID = activeStationProfileID else {
            return "QRZ check unavailable. Refresh Incoming and open the station log."
        }
        let previouslyUnverified = isUnverifiedLocalIncomingRequest(request)
        let local = incomingCandidates(request)
        let actualTime: String? = previouslyUnverified && local.count == 1
            ? QSOIdentity.normalizedTime(local[0]["TIME_ON"].isEmpty ? local[0]["TIME_OFF"] : local[0]["TIME_ON"])
            : nil
        let result = await checkQRZIncomingReceipt(request, verifiedLocalTime: actualTime)
        guard activeStationProfileID == profileID else { return "QRZ check stopped because the station changed." }
        if case .checked(let matches, let sameDay) = result {
            if let match = IncomingContactReview.uniqueConfirmedQRZReceiptMatch(matches) {
                return await recoverConfirmedQRZIncomingReceipt(match, request: request, expectedProfileID: profileID)
            }
            return await recoverUniqueLocalQRZReceipt(request, expectedProfileID: profileID, knownSameDay: sameDay)
        }
        if case .unavailable(let reason) = result { return "QRZ check unavailable. \(reason)" }
        return "QRZ check unavailable."
    }

    /// A local candidate and an accepted/duplicate upload do not prove that QRZ
    /// matched an Incoming request. Preserve the QSO and upload history while
    /// removing provisional links for requests still returned by QRZ.
    func reconcileUnverifiedLocalIncomingLinks() throws {
        guard isOwnStationLogOpen, !isIncomingRecoveryBusy else { return }
        let evidence = "Unique confirmed local QSO matching callsign and QSO date; actual UTC time and band copied from the station log with operator authorization"
        let previous = qsoRecords
        var changed = false
        for index in qsoRecords.indices {
            var fields = qsoRecords[index].fields
            guard fields["APP_YAAM_INCOMING_EVIDENCE"] == evidence,
                  UploadStationPolicy.matches(fields, stationCallsign: currentStationCallsign) else { continue }
            var links = QRZIncomingRecoveryArchive.linkedKeys(fields)
            let pending = links.intersection(qrzIncomingArchive.lastReturnedKeys)
            guard !pending.isEmpty else { continue }
            links.subtract(pending)
            var unverified = Set<String>()
            if let data = fields["APP_YAAM_INCOMING_UNVERIFIED_REQUESTS"]?.data(using: .utf8),
               let saved = try? JSONDecoder().decode([String].self, from: data) { unverified.formUnion(saved) }
            unverified.formUnion(pending)
            fields["APP_YAAM_INCOMING_UNVERIFIED_REQUESTS"] = String(data: try JSONEncoder().encode(unverified.sorted()), encoding: .utf8)
            fields["APP_YAAM_INCOMING_UNVERIFIED_IDENTITY"] = QSOIdentity.exactKey(fields: fields)
            fields["APP_YAAM_INCOMING_REQUESTS"] = String(data: try JSONEncoder().encode(links.sorted()), encoding: .utf8)
            if let legacy = fields["APP_YAAM_INCOMING_REQUEST"], pending.contains(legacy) {
                fields["APP_YAAM_INCOMING_REQUEST"] = links.sorted().first
            }
            fields["APP_YAAM_INCOMING_EVIDENCE"] = nil
            fields["APP_YAAM_INCOMING_VERIFIED_AT"] = nil
            if let data = fields["APP_YAAM_PREVIOUS_QRZ_STATUS"]?.data(using: .utf8),
               let history = try? JSONDecoder().decode([String: String].self, from: data) {
                for (key, value) in history where fields[key] == nil { fields[key] = value }
            }
            qsoRecords[index].fields = fields
            changed = true
        }
        guard changed else { return }
        do { try persistIncomingRecovery(jobs: []) }
        catch { qsoRecords = previous; throw error }
    }

    func isUnverifiedLocalIncomingRequest(_ request: QRZIncomingConfirmation) -> Bool {
        qsoRecords.contains { record in
            guard record["APP_YAAM_INCOMING_UNVERIFIED_IDENTITY"] == QSOIdentity.exactKey(fields: record.fields),
                  let data = record["APP_YAAM_INCOMING_UNVERIFIED_REQUESTS"].data(using: .utf8),
                  let keys = try? JSONDecoder().decode([String].self, from: data) else { return false }
            return keys.contains(request.recoveryKey)
        }
    }

    func incomingActivityWindows(_ request: QRZIncomingConfirmation) -> [IncomingActivityWindow] {
        guard isOwnStationLogOpen else { return [] }
        let station = currentStationCallsign
        let fields = qsoRecords.compactMap { record -> [String: String]? in
            guard UploadStationPolicy.matches(record.fields, stationCallsign: station) else { return nil }
            return record.fields
        }
        return IncomingActivitySearch.windows(records: fields, date: request.qsoDate, callsign: request.callsign)
    }

    func incomingCandidates(_ request: QRZIncomingConfirmation) -> [QSORecordModel] {
        qsoRecords.filter {
            IncomingContactReview.clean($0["CALL"]) == IncomingContactReview.clean(request.callsign) &&
            (request.qsoDate.isEmpty || QSOIdentity.normalizedDate($0["QSO_DATE"]) == QSOIdentity.normalizedDate(request.qsoDate)) &&
            isOwnStationLogOpen && UploadStationPolicy.matches($0.fields, stationCallsign: currentStationCallsign)
        }
    }

    func incomingReceiptTimeCandidates(_ request: QRZIncomingConfirmation) -> (time: String, records: [QSORecordModel])? {
        guard isOwnStationLogOpen,
              let match = IncomingContactReview.receiptTimeMatchIndexes(
                requestedAt: request.requestedAt,
                qsoDate: request.qsoDate,
                callsign: request.callsign,
                records: qsoRecords.map(\.fields)
              ) else { return nil }
        let records = match.indexes.compactMap { index -> QSORecordModel? in
            guard qsoRecords.indices.contains(index) else { return nil }
            let record = qsoRecords[index]
            return UploadStationPolicy.matches(record.fields, stationCallsign: currentStationCallsign) ? record : nil
        }
        return (match.time, records)
    }

    func checkQRZIncomingReceipt(_ request: QRZIncomingConfirmation, verifiedLocalTime: String? = nil) async -> QRZIncomingReceiptCheck {
        guard let profileID = activeStationProfileID, isOwnStationLogOpen,
              IncomingContactReview.isValidQSODate(request.qsoDate) else {
            return .unavailable("Open this station's own log and use a request with a valid QSO date.")
        }
        let hint = IncomingContactReview.requestedTimeHint(requestedAt: request.requestedAt, qsoDate: request.qsoDate)
        guard !isSyncingAPI, !isUnifiedSyncRunning, !isLoading else {
            return .unavailable("Wait for the current sync to finish, then try again.")
        }
        // Incoming batch checks are useful only if YAAM can read the station's saved
        // QRZ key. The vault may be session-locked after launch, in which case a
        // passive key lookup returns an empty value and never presents authentication.
        // Ask once at the point of use so the batch can proceed after the operator
        // unlocks the vault, without sending a series of failed requests.
        if !CredentialVault.isVaultSessionUnlocked {
            let unlocked = await CredentialVault.authenticateWithBiometrics(
                reason: "Unlock YAAM to check QRZ Incoming requests against your logbook."
            )
            guard unlocked, CredentialVault.isVaultSessionUnlocked else {
                return .unavailable("QRZ check cancelled. Unlock the credential vault with Touch ID or your Mac password, then retry.")
            }
        }
        // Keychain access can block while macOS resolves vault or login-keychain state.
        // Keep it off the main actor so the Incoming window remains responsive.
        let key = await Task.detached(priority: .userInitiated) {
            CredentialVault.qrzLogbookKey(stationID: profileID.uuidString)
        }.value
        guard activeStationProfileID == profileID, isOwnStationLogOpen else {
            return .unavailable("The active station changed while YAAM was reading the saved QRZ key. Run the check again.")
        }
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let savedKeyHint = CredentialVault.hasStationQRZAPIKeyPresenceHint(profileID: profileID) ||
                CredentialVault.hasStoredValuePresenceHint(for: .qrzAPIKey)
            if savedKeyHint {
                return .unavailable(CredentialVault.accessFailureMessage ??
                    "A QRZ API key is saved, but YAAM could not read it. Check the credential vault in Settings, then retry.")
            }
            return .unavailable("Add a QRZ Logbook API key in Settings to run this read-only check.")
        }
        do {
            let records = try await ConfirmationDownloadService.fetchQRZReceiptRecords(
                callsign: request.callsign, qsoDate: request.qsoDate, apiKey: key, userAgent: "YAAM-QSL-Hub"
            )
            guard activeStationProfileID == profileID, isOwnStationLogOpen else {
                return .unavailable("The active station or request changed before QRZ returned the result. Run the check again.")
            }
            let matches = (verifiedLocalTime ?? hint).map {
                IncomingContactReview.matchingQRZReceiptRecords(
                    records, callsign: request.callsign, qsoDate: request.qsoDate, time: $0
                )
            } ?? []
            let sameDayCandidates = IncomingContactReview.sameDayQRZReceiptRecords(
                records, callsign: request.callsign, qsoDate: request.qsoDate
            )
            return .checked(matches: matches, sameDayCandidates: sameDayCandidates)
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    func recoverConfirmedQRZIncomingReceipt(
        _ match: QRZIncomingReceiptBandMatch,
        request: QRZIncomingConfirmation,
        expectedProfileID: UUID
    ) async -> String {
        guard match.confirmed,
              isOwnStationLogOpen,
              activeStationProfileID == expectedProfileID else {
            return "Automatic recovery skipped because this QRZ match is no longer confirmed or the station log is not open."
        }
        let fields = match.fields
        let call = IncomingContactReview.clean(fields["CALL"] ?? "")
        let date = QSOIdentity.normalizedDate(fields["QSO_DATE"] ?? "")
        let time = QSOIdentity.normalizedTime(fields["TIME_ON"]?.isEmpty == false ? fields["TIME_ON"]! : (fields["TIME_OFF"] ?? ""))
        let band = QSOIdentity.resolvedBand(fields)
        let mode = QSOIdentity.effectiveMode(fields)
        guard call == IncomingContactReview.clean(request.callsign),
              date == QSOIdentity.normalizedDate(request.qsoDate),
              time == match.time, time.count == 6,
              band == match.band, IncomingContactReview.receiptProbeBands.contains(band),
              mode == match.mode, !mode.isEmpty else {
            return "QRZ found a confirmed candidate, but its QSO fields are incomplete or inconsistent. Nothing was saved or uploaded."
        }
        let candidates = incomingCandidates(request)
        let exactCandidates = candidates.filter { QSOIdentity.exactKey(fields: $0.fields) == QSOIdentity.exactKey(fields: fields) }
        guard candidates.isEmpty || (candidates.count == 1 && exactCandidates.count == 1) else {
            return "QRZ confirmed \(call) at \(time) UTC on \(band) (\(mode)), but local call/date records conflict. Review the local candidates first. Nothing was saved or uploaded."
        }

        var review = IncomingContactReview()
        review.call = call
        review.date = date
        review.time = time
        review.band = band
        review.mode = mode
        review.station = currentStationCallsign
        review.evidence = "Unique confirmed QRZ Logbook ADIF record matching Request Received hour and minute"
        review.qrzAlreadyLogged = true
        review.verified = true

        let record: QSORecordModel
        do {
            record = try saveIncomingReview(review, request: request, sourceFields: fields)
        } catch {
            return "QRZ confirmed \(call) at \(time) UTC on \(band) (\(mode)), but YAAM could not safely save it. \(error.localizedDescription)"
        }
        let profileID = expectedProfileID
        let reviewResult = await QRZIncomingScraper.shared.confirmIncomingReview(request: request, fields: fields)
        guard activeStationProfileID == profileID else {
            return "Saved \(call) locally; the active station changed before uploads."
        }
        _ = await processQSLQueue(providers: incomingRecoveryProvidersForSync, qsoIDs: [record.id])
        guard activeStationProfileID == profileID else {
            return "Saved \(call) locally at \(time) UTC on \(band) (\(mode)); the active station changed before uploads finished."
        }
        let refreshed = await refreshQRZIncomingRequestsForAutomation()
        guard activeStationProfileID == profileID else {
            return "Saved \(call) locally, but the active station changed before QRZ Incoming could be verified."
        }
        guard refreshed, !qrzIncomingArchive.isCurrentlyReturned(request) else {
            return "\(reviewResult) \(qslHubStatus)"
        }
        let followUp = incomingRecoveryUploadsNeedAttention ? "Recovered contact, upload follow-up required — " : "Congratulations — recovered "
        return "\(followUp)\(call), \(date) \(time) UTC, \(band), \(mode). The request disappeared from QRZ Incoming after refresh. QRZ already has this QSO, so no duplicate was sent. Other configured, enabled destinations were processed. \(qslHubStatus)"
    }

    /// Link an existing, uniquely matching confirmed local QSO to a current QRZ Incoming request.
    /// Request Received is only a search hint. The caller must require one confirmed local record
    /// matching its date and HHMM, and this method refuses to add a duplicate QRZ record.
    func saveConfirmedLocalQRZIncomingReceipt(
        _ candidate: QSORecordModel,
        request: QRZIncomingConfirmation,
        expectedProfileID: UUID,
        useActualLocalTime: Bool = false,
        verifiedAbsentFromQRZ: Bool = false
    ) throws -> QSORecordModel {
        func fail(_ message: String) -> NSError {
            NSError(domain: "IncomingReview", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard activeStationProfileID == expectedProfileID, isOwnStationLogOpen,
              UploadStationPolicy.matches(candidate.fields, stationCallsign: currentStationCallsign) else {
            throw fail("The active station changed or its own log is not open. Nothing was saved or uploaded.")
        }
        guard candidate.isConfirmed else {
            throw fail("The local QSO is not confirmed. Nothing was saved or uploaded.")
        }
        let hint = IncomingContactReview.requestedTimeHint(requestedAt: request.requestedAt, qsoDate: request.qsoDate)
        guard IncomingContactReview.isValidQSODate(request.qsoDate), useActualLocalTime || hint != nil else {
            throw fail("A valid QSO date and, for time-hint matching, a same-date time hint are required.")
        }
        if useActualLocalTime {
            let candidates = incomingCandidates(request).filter {
                UploadStationPolicy.matches($0.fields, stationCallsign: currentStationCallsign)
            }
            guard candidates.count == 1, candidates.first?.id == candidate.id else {
                throw fail("There is not exactly one local QSO for this callsign and date. Nothing was saved or uploaded.")
            }
        } else {
            guard let localCandidates = incomingReceiptTimeCandidates(request),
                  localCandidates.records.count == 1,
                  localCandidates.records.first?.id == candidate.id else {
                throw fail("There is not exactly one local QSO matching this request's date and HHMM. Nothing was saved or uploaded.")
            }
        }
        let call = IncomingContactReview.clean(candidate["CALL"])
        let date = QSOIdentity.normalizedDate(candidate["QSO_DATE"])
        let time = QSOIdentity.normalizedTime(candidate["TIME_ON"].isEmpty ? candidate["TIME_OFF"] : candidate["TIME_ON"])
        let band = QSOIdentity.resolvedBand(candidate.fields)
        let mode = QSOIdentity.effectiveMode(candidate.fields)
        guard call == IncomingContactReview.clean(request.callsign),
              date == QSOIdentity.normalizedDate(request.qsoDate),
              time.count == 6, (useActualLocalTime || time.prefix(4) == (hint ?? "").prefix(4)),
              IncomingContactReview.receiptProbeBands.contains(band), !mode.isEmpty else {
            throw fail("The local QSO fields do not match this request's callsign, date, HHMM, or supported band. Nothing was saved or uploaded.")
        }
        guard !QSLUploadStatus.isSent(candidate.fields, to: .qrz) || (useActualLocalTime && verifiedAbsentFromQRZ) else {
            throw fail("This QSO is already recorded in QRZ. No duplicate was submitted, and the Incoming request still needs review.")
        }

        var review = IncomingContactReview()
        review.call = call
        review.date = date
        review.time = time
        review.band = band
        review.mode = mode
        review.station = currentStationCallsign
        review.verified = true
        review.evidence = useActualLocalTime
            ? "Unique confirmed local QSO matching callsign and QSO date; actual UTC time and band copied from the station log with operator authorization"
            : "Unique confirmed local QSO matching the request date and Request Received HHMM hint; QSO fields copied from the station log"
        return try saveIncomingReview(review, request: request, resetStaleQRZStatus: useActualLocalTime && verifiedAbsentFromQRZ)
    }

    /// The operator authorized the actual local time for a unique confirmed callsign/date.
    /// Recheck all dates for this call before treating any old QRZ marks as stale.
    func recoverUniqueLocalQRZReceipt(
        _ request: QRZIncomingConfirmation, expectedProfileID: UUID,
        knownSameDay: [QRZIncomingReceiptBandMatch] = []
    ) async -> String {
        let candidates = incomingCandidates(request).filter {
            UploadStationPolicy.matches($0.fields, stationCallsign: currentStationCallsign)
        }
        guard candidates.count == 1, let candidate = candidates.first, candidate.isConfirmed,
              activeStationProfileID == expectedProfileID, incomingRecoveryProvidersForSync.contains(.qrz) else {
            return "No unique confirmed local QSO or QRZ upload is not enabled. Nothing was uploaded."
        }
        if !knownSameDay.isEmpty {
            let actual = knownSameDay.filter { IncomingContactReview.sameReceiptQSOByMinute(candidate.fields, $0.fields) }
            if let match = IncomingContactReview.uniqueConfirmedQRZReceiptMatch(actual) {
                return await recoverConfirmedQRZIncomingReceipt(match, request: request, expectedProfileID: expectedProfileID)
            }
            return "QRZ has a same-date record with conflicting or unconfirmed details. Nothing was duplicated."
        }
        let key = await Task.detached(priority: .userInitiated) {
            CredentialVault.qrzLogbookKey(stationID: expectedProfileID.uuidString)
        }.value
        guard !key.isEmpty, activeStationProfileID == expectedProfileID else {
            return "QRZ credentials or station unavailable. Nothing was uploaded."
        }
        do {
            let presence = try await ConfirmationDownloadService.checkQRZ(
                fields: candidate.fields, apiKey: key, userAgent: "YAAM-QSL-Hub"
            )
            guard activeStationProfileID == expectedProfileID, isOwnStationLogOpen,
                  let current = qsoRecords.first(where: { $0.id == candidate.id }), current.fields == candidate.fields else {
                return "The station or local QSO changed. Nothing was uploaded."
            }
            switch presence {
            case .confirmed, .uploadedPending:
                var review = IncomingContactReview()
                review.call = IncomingContactReview.clean(candidate["CALL"])
                review.date = QSOIdentity.normalizedDate(candidate["QSO_DATE"])
                review.time = QSOIdentity.normalizedTime(candidate["TIME_ON"].isEmpty ? candidate["TIME_OFF"] : candidate["TIME_ON"])
                review.band = QSOIdentity.resolvedBand(candidate.fields)
                review.mode = QSOIdentity.effectiveMode(candidate.fields)
                review.station = currentStationCallsign
                review.verified = true
                review.qrzAlreadyLogged = true
                review.evidence = "Unique confirmed local QSO; live QRZ lookup found the existing contact using its actual logged details"
                let saved = try saveIncomingReview(review, request: request)
                let reviewResult = await QRZIncomingScraper.shared.confirmIncomingReview(request: request, fields: candidate.fields)
                guard activeStationProfileID == expectedProfileID else {
                    return "Saved locally; the active station changed before uploads."
                }
                _ = await processQSLQueue(providers: incomingRecoveryProvidersForSync, qsoIDs: [saved.id])
                let refreshed = await refreshQRZIncomingRequestsForAutomation()
                if presence == .confirmed && refreshed && !qrzIncomingArchive.isCurrentlyReturned(request) {
                    return "Congratulations — recovered \(review.call). QRZ confirmed the existing QSO and Incoming no longer lists the request. Other enabled queues were processed."
                }
                return "\(reviewResult) \(qslHubStatus)"
            case .absent:
                break
            case .unavailable:
                return "QRZ could not verify the existing QSO. Nothing was uploaded."
            }
            if qslQueueJobs.contains(where: {
                $0.qsoID == candidate.id && $0.provider == .qrz && $0.state == .succeeded
            }) {
                _ = await processQSLQueue(providers: incomingRecoveryProvidersForSync, qsoIDs: [candidate.id])
                return "Recovered contact, upload follow-up required — QRZ previously accepted or reported a duplicate for \(candidate["CALL"]), but the live lookup cannot verify it. No repeat QRZ upload was sent."
            }
            let records = try await ConfirmationDownloadService.fetchQRZReceiptRecords(
                callsign: request.callsign, qsoDate: request.qsoDate, apiKey: key,
                userAgent: "YAAM-QSL-Hub", allDates: true
            )
            guard activeStationProfileID == expectedProfileID, isOwnStationLogOpen else {
                return "The active station changed. Nothing was uploaded."
            }
            guard let current = qsoRecords.first(where: { $0.id == candidate.id }), current.fields == candidate.fields else {
                return "The local QSO changed during the QRZ lookup. Nothing was uploaded."
            }
            let day = QSOIdentity.normalizedDate(request.qsoDate)
            guard records.allSatisfy({
                QSOIdentity.clean($0["CALL"] ?? "") == IncomingContactReview.clean(request.callsign) &&
                QSOIdentity.normalizedDate($0["QSO_DATE"] ?? "").count == 8
            }) else { return "QRZ returned incomplete records. Nothing was uploaded." }
            let sameDay = records.filter { QSOIdentity.normalizedDate($0["QSO_DATE"] ?? "") == day }
            if !sameDay.isEmpty {
                let actualMatches = sameDay.filter { IncomingContactReview.sameReceiptQSOByMinute(candidate.fields, $0) }
                if actualMatches.count == 1,
                   let confirmed = IncomingContactReview.uniqueConfirmedQRZReceiptMatch(
                    IncomingContactReview.sameDayQRZReceiptRecords(actualMatches, callsign: request.callsign, qsoDate: request.qsoDate)
                   ) {
                    return await recoverConfirmedQRZIncomingReceipt(confirmed, request: request, expectedProfileID: expectedProfileID)
                }
                return "QRZ already has a record for this call and date. Nothing was duplicated; review the existing QRZ record."
            }
            let saved = try saveConfirmedLocalQRZIncomingReceipt(
                candidate, request: request, expectedProfileID: expectedProfileID,
                useActualLocalTime: true, verifiedAbsentFromQRZ: true
            )
            return await uploadAndVerifyRecoveredLocalQRZIncomingReceipt(
                saved, request: request, expectedProfileID: expectedProfileID
            )
        } catch {
            return "Local recovery stopped before upload. Check the QRZ lookup and local QSO details."
        }
    }

    func uploadAndVerifyRecoveredLocalQRZIncomingReceipt(
        _ record: QSORecordModel,
        request: QRZIncomingConfirmation,
        expectedProfileID: UUID
    ) async -> String {
        let call = IncomingContactReview.clean(record["CALL"])
        let date = QSOIdentity.normalizedDate(record["QSO_DATE"])
        let time = QSOIdentity.normalizedTime(record["TIME_ON"].isEmpty ? record["TIME_OFF"] : record["TIME_ON"])
        let band = QSOIdentity.resolvedBand(record.fields)
        let mode = QSOIdentity.effectiveMode(record.fields)
        _ = await processQSLQueue(providers: incomingRecoveryProvidersForSync, qsoIDs: [record.id])
        guard activeStationProfileID == expectedProfileID, isOwnStationLogOpen else {
            return "Saved \(call) locally at \(time) UTC on \(band) (\(mode)); the active station changed before upload verification."
        }
        let key = await Task.detached(priority: .userInitiated) {
            CredentialVault.qrzLogbookKey(stationID: expectedProfileID.uuidString)
        }.value
        let qrzConfirmed = (try? await ConfirmationDownloadService.checkQRZ(
            fields: record.fields, apiKey: key, userAgent: "YAAM-QSL-Hub"
        )) == .confirmed
        let refreshed = await refreshQRZIncomingRequestsForAutomation()
        guard activeStationProfileID == expectedProfileID else {
            return "Saved \(call) locally, but the active station changed before QRZ Incoming could be verified."
        }
        let currentRecord = qsoRecords.first(where: { $0.id == record.id }) ?? record
        let qrzAccepted = QSLUploadStatus.isSent(currentRecord.fields, to: .qrz)
        guard refreshed, qrzAccepted, qrzConfirmed, !qrzIncomingArchive.isCurrentlyReturned(request) else {
            return "Recovered contact, upload follow-up required — saved \(call), \(date) \(time) UTC, \(band), \(mode) from the unique confirmed local QSO. Request Received supplied only an HHMM search hint. QRZ confirmation or removal from Incoming has not been verified. \(qslHubStatus)"
        }
        let followUp = incomingRecoveryUploadsNeedAttention ? "Recovered contact, upload follow-up required — " : "Congratulations — recovered "
        return "\(followUp)\(call), \(date) \(time) UTC, \(band), \(mode). QRZ confirmed the QSO and this request disappeared from Incoming. Other configured, enabled destinations were processed. \(qslHubStatus)"
    }

    private var incomingRecoveryUploadsNeedAttention: Bool {
        IncomingRecoveryUploadOutcome.requiresFollowUp(qslHubStatus)
    }

    private var incomingRecoveryProvidersForSync: Set<QSLProvider> {
        let enabled = QSLSyncAll.switchedOn(stored: UserDefaults.standard.string(forKey: "stationWorkspace.enabledProviders"))
        return QSLSyncAll.incomingRecoveryProviders.intersection(qslConfiguredProvidersForSync()).intersection(enabled)
    }

    var isIncomingRecoveryBusy: Bool {
        isProcessingQSLQueue || isLoading || isSyncingAPI || isUnifiedSyncRunning || isCloudSyncRunning ||
        QSLSyncEngine.shared.isSyncing || ZeroClickCloudUploadDaemon.shared.isUploading || ZeroClickCloudUploadDaemon.shared.isFlushingQueue
    }

    /// One durable action: verified local record plus the three service intents. No network or confirmation side effects.
    func saveIncomingReview(
        _ review: IncomingContactReview,
        request: QRZIncomingConfirmation,
        sourceFields: [String: String]? = nil,
        resetStaleQRZStatus: Bool = false
    ) throws -> QSORecordModel {
        func fail(_ message: String) -> NSError { NSError(domain: "IncomingReview", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        if let problem = review.problem { throw fail(problem) }
        guard let profileID = activeStationProfileID else { throw fail("Choose an active station first.") }
        guard !isIncomingRecoveryBusy else { throw fail("Wait for the current sync or upload to finish before recovering a contact.") }
        guard isOwnStationLogOpen, IncomingContactReview.clean(currentStationCallsign) == review.fields["STATION_CALLSIGN"],
              !isSelfContact(review.fields) else { throw fail("Open the matching station's own log before saving.") }
        guard review.fields["CALL"] == IncomingContactReview.clean(request.callsign) else { throw fail("The worked callsign must match this request.") }
        if let sourceFields {
            guard IncomingContactReview.sameReceiptQSOByMinute(review.fields, sourceFields),
                  QSOIdentity.normalizedTime(sourceFields["TIME_ON"]?.isEmpty == false ? sourceFields["TIME_ON"]! : (sourceFields["TIME_OFF"] ?? "")) == QSOIdentity.normalizedTime(review.time),
                  UploadStationPolicy.matches(sourceFields, stationCallsign: currentStationCallsign) else {
                throw fail("The source QSO conflicts with the reviewed contact or station.")
            }
        }
        let exact = qsoRecords.filter {
            QSOIdentity.exactKey(fields: $0.fields) == QSOIdentity.exactKey(fields: review.fields) &&
            UploadStationPolicy.matches($0.fields, stationCallsign: currentStationCallsign)
        }
        guard exact.count <= 1 else { throw fail("Multiple local records match. Resolve the duplicate records in the log first.") }
        guard !exact.isEmpty || incomingCandidates(request).isEmpty || review.separateContact else {
            throw fail("A local candidate exists. Correct it in the log editor and review again, or explicitly verify this is a separate contact.")
        }
        let linked = qsoRecords.filter {
            QRZIncomingRecoveryArchive.linkedKeys($0.fields).contains(request.recoveryKey) &&
            UploadStationPolicy.matches($0.fields, stationCallsign: currentStationCallsign)
        }
        guard linked.allSatisfy({ QSOIdentity.exactKey(fields: $0.fields) == QSOIdentity.exactKey(fields: review.fields) }) else {
            throw fail("This request is already linked to another contact. Review that local record instead of creating a duplicate.")
        }
        var fields = exact.first?.fields ?? sourceFields?.filter { !$0.key.uppercased().hasPrefix("APP_YAAM_") } ?? review.fields
        if resetStaleQRZStatus {
            let keys = ["QRZCOM_QSO_UPLOAD_STATUS", "QRZCOM_QSO_UPLOAD_DATE", "QRZCOM_QSO_DOWNLOAD_STATUS",
                        "QRZLOG_QSL_RCVD", "QRZCOM_QSL_RCVD", "APP_QRZLOG_STATUS", "APP_QRZLOG_LOGID",
                        "APP_QRZLOG_QSLDATE", "APP_YAAM_QRZ_VERIFIED_PRESENT"]
            var previous = fields.filter { keys.contains($0.key) }
            if let saved = fields["APP_YAAM_PREVIOUS_QRZ_STATUS"]?.data(using: .utf8),
               let history = try? JSONDecoder().decode([String: String].self, from: saved) {
                previous = history.merging(previous) { _, current in current }
            }
            fields["APP_YAAM_PREVIOUS_QRZ_STATUS"] = String(data: try JSONEncoder().encode(previous), encoding: .utf8)
            for key in keys { fields.removeValue(forKey: key) }
            if fields["APP_YAAM_REMOTE_CONFIRMATION_IMPORTED"]?.uppercased() == "QRZ" {
                fields.removeValue(forKey: "APP_YAAM_REMOTE_CONFIRMATION_IMPORTED")
            }
        }
        if exact.isEmpty, sourceFields != nil {
            fields.merge(review.fields) { _, reviewed in reviewed }
        }
        fields["STATION_CALLSIGN"] = review.fields["STATION_CALLSIGN"]
        if let qrzAlreadyLogged = review.qrzAlreadyLogged {
            fields["APP_YAAM_QRZ_VERIFIED_PRESENT"] = qrzAlreadyLogged ? "Y" : nil
        }
        var requestKeys = QRZIncomingRecoveryArchive.linkedKeys(fields)
        requestKeys.insert(request.recoveryKey)
        fields["APP_YAAM_INCOMING_REQUESTS"] = String(data: try JSONEncoder().encode(requestKeys.sorted()), encoding: .utf8)
        if fields["APP_YAAM_INCOMING_REQUEST"] == nil { fields["APP_YAAM_INCOMING_REQUEST"] = request.recoveryKey }
        fields["APP_YAAM_INCOMING_EVIDENCE"] = review.evidence
        fields["APP_YAAM_INCOMING_VERIFIED_AT"] = ISO8601DateFormatter().string(from: Date())
        var record = exact.first ?? QSORecordModel(index: qsoRecords.count + 1, fields: fields)
        record.fields = fields
        let previous = qsoRecords
        let previousHeaders = tableHeaders
        if let index = qsoRecords.firstIndex(where: { $0.id == record.id }) { qsoRecords[index] = record }
        else { qsoRecords.append(record) }
        tableHeaders.append(contentsOf: fields.keys.filter { !tableHeaders.contains($0) }.sorted())
        var priorJobs = qslQueueJobs
        if resetStaleQRZStatus {
            for index in priorJobs.indices where priorJobs[index].qsoID == record.id && priorJobs[index].provider == .qrz {
                priorJobs[index].state = .queued
                priorJobs[index].nextAttemptAt = nil
            }
        }
        let jobs = QSLSyncAll.queueChanges(
            records: [(id: record.id, fields: record.fields)], profileID: profileID,
            providers: incomingRecoveryProvidersForSync, existingJobs: priorJobs
        )
        do { try persistIncomingRecovery(jobs: jobs) }
        catch { qsoRecords = previous; tableHeaders = previousHeaders; throw error }
        for job in jobs {
            if let index = qslQueueJobs.firstIndex(where: { $0.qsoID == job.qsoID && $0.provider == job.provider }) {
                qslQueueJobs[index] = job
            } else { qslQueueJobs.append(job) }
        }
        qslHubStatus = "Contact saved locally; service status is available in the QSL Hub"
        retainQRZIncomingRecovery(request)
        refreshAwardProgress()
        updateMobileCompanionSnapshot()
        return record
    }
    func incomingRecoveryRecord(_ request: QRZIncomingConfirmation) -> QSORecordModel? {
        guard isOwnStationLogOpen else { return nil }
        let linked = qsoRecords.filter {
            QRZIncomingRecoveryArchive.linkedKeys($0.fields).contains(request.recoveryKey) &&
            UploadStationPolicy.matches($0.fields, stationCallsign: currentStationCallsign)
        }
        return linked.count == 1 ? linked.first : nil
    }

    func incomingRecoveryStatus(_ record: QSORecordModel, provider: QSLProvider) -> String {
        if provider == .qrz, record["APP_YAAM_QRZ_VERIFIED_PRESENT"] == "Y" { return "Recorded in QRZ · verified by you" }
        if QSLUploadStatus.isSent(record.fields, to: provider) { return "Accepted / already recorded" }
        guard let job = qslQueueJobs.first(where: {
            $0.stationProfileID == activeStationProfileID && $0.qsoID == record.id && $0.provider == provider
        }) else { return "Not queued — review and save to prepare" }
        switch job.state {
        case .succeeded: return "Accepted / already recorded"
        case .queued: return "Queued"
        case .uploading: return "Uploading"
        case .retry: return "Waiting to retry: " + job.message
        case .failed, .blocked: return "Needs attention: " + job.message
        }
    }
}

