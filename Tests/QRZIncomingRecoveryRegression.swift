// Run with Tests/run-incoming-recovery-regressions.sh; no live accounts or database are used.
import Foundation

@MainActor final class QRZIncomingScraper {
    static let shared = QRZIncomingScraper()
    func confirmIncomingReview(request: QRZIncomingConfirmation, fields: [String: String]) async -> String {
        "Review not submitted in regression tests."
    }
}

struct QSORecordModel: Identifiable, Equatable {
    var isConfirmed = false
    var id = UUID(); var index: Int; var fields: [String:String]
    subscript(_ key: String) -> String { fields[key] ?? "" }
}
@MainActor final class AppState {
    var qsoRecords: [QSORecordModel] = []; var tableHeaders = ["CALL"]
    var activeStationProfileID: UUID? = UUID()
    var activeQRZAPIKey = ""
    var qslQueueJobs: [QSLQueueJob] = []
    var qrzIncomingArchive = QRZIncomingRecoveryArchive()
    var incomingRefreshSucceeds = true
    func refreshQRZIncomingRequestsForAutomation() async -> Bool { incomingRefreshSucceeds }
    var configuredProviders = Set(QSLProvider.allCases)
    func qslConfiguredProvidersForSync() -> Set<QSLProvider> { configuredProviders }
    var qslHubStatus = ""
    var isProcessingQSLQueue = false, isLoading = false, isSyncingAPI = false, isUnifiedSyncRunning = false, isCloudSyncRunning = false
    var persistedJobs: [QSLQueueJob] = []
    func retainQRZIncomingRecovery(_ request: QRZIncomingConfirmation) {}
    var currentStationCallsign = "EP2AES"; var isOwnStationLogOpen = true
    var rejectSave = false; var saveCount = 0
    func isSelfContact(_ fields: [String:String]) -> Bool { fields["CALL"] == currentStationCallsign }
    func persistIncomingRecovery(jobs: [QSLQueueJob]) throws {
        if rejectSave { throw NSError(domain: "TestDiskFailure", code: 1) }; saveCount += 1; persistedJobs = jobs
    }
    func refreshAwardProgress() {}
    func updateMobileCompanionSnapshot() {}
    func processQSLQueue(providers: Set<QSLProvider>? = nil, qsoIDs: Set<UUID>? = nil) async -> [QSLPassSummary] { [] }
}
nonisolated enum TargetedProviderCheckState: Equatable {
    case confirmed, uploadedPending, absent, unavailable(String)
}
nonisolated enum ConfirmationDownloadService {
    static func checkQRZ(fields: [String: String], apiKey: String, userAgent: String) async throws -> TargetedProviderCheckState { .absent }
    static func fetchQRZReceiptRecords(callsign: String, qsoDate: String, apiKey: String, userAgent: String, allDates: Bool = false) async throws -> [[String: String]] { [] }
}
nonisolated enum CredentialVault {
    static var accessFailureMessage: String? { nil }
    static var isVaultSessionUnlocked = true
    static var unlockResult = true
    static var unlockCallCount = 0
    static func authenticateWithBiometrics(reason: String) async -> Bool { unlockCallCount += 1; return unlockResult }
    static func qrzLogbookKey(stationID: String?) -> String { "" }
    static func hasStationQRZAPIKeyPresenceHint(profileID: UUID) -> Bool { false }
    static func hasStoredValuePresenceHint(for credential: SecureCredential) -> Bool { false }
}
enum SecureCredential { case qrzAPIKey }
@MainActor final class QSLSyncEngine { static let shared = QSLSyncEngine(); var isSyncing = false }
@MainActor final class ZeroClickCloudUploadDaemon {
    static let shared = ZeroClickCloudUploadDaemon(); var isUploading = false; var isFlushingQueue = false
}
actor TQSLCoordinator {
    static let shared = TQSLCoordinator()
    func execute(
        adifContent: String? = nil,
        adifFileURL: URL? = nil,
        stationLocation: String? = nil,
        certificatePassword: String? = nil,
        customExecutablePath: String? = nil,
        securityBookmark: Data? = nil,
        timeoutSeconds: TimeInterval = 45.0
    ) async -> (success: Bool, message: String) { (false, "TQSL is not run in this test") }
}


@main struct QRZIncomingRecoveryRegression {
    @MainActor static func main() async throws {
        let state = AppState()
        let request = QRZIncomingConfirmation(callsign: "W1AW", qsoDate: "20261020", requestedAt: "", rawSummary: "", qsoID: "42")
        let noKeyRequest = QRZIncomingConfirmation(callsign: "W1AW", qsoDate: "2026-10-20", requestedAt: "2026-10-20 12:34:56", rawSummary: "", qsoID: "43")
        CredentialVault.isVaultSessionUnlocked = false
        CredentialVault.unlockResult = false
        let promptsBeforeLockCheck = CredentialVault.unlockCallCount
        if case .unavailable(let reason) = await state.checkQRZIncomingReceipt(noKeyRequest) {
            precondition(reason.contains("cancelled") && reason.contains("Unlock"), "A locked vault must explain how to retry")
        } else { preconditionFailure("A cancelled vault unlock must stop before QRZ key access") }
        precondition(CredentialVault.unlockCallCount == promptsBeforeLockCheck + 1)
        CredentialVault.isVaultSessionUnlocked = true
        CredentialVault.unlockResult = true
        if case .unavailable(let reason) = await state.checkQRZIncomingReceipt(noKeyRequest) {
            precondition(reason.contains("Add a QRZ Logbook API key"), "No saved-key hint should explain that an API key is needed")
        } else { preconditionFailure("A missing QRZ key must stop before the network request") }
        let autoState = AppState()
        let confirmedFields = [
            "CALL": "W1AW", "QSO_DATE": "20261020", "TIME_ON": "123456",
            "BAND": "20M", "MODE": "FT8", "FREQ": "14.074", "RST_SENT": "-12", "QRZLOG_QSL_RCVD": "Y"
        ]
        let confirmedMatch = QRZIncomingReceiptBandMatch(
            band: "20M", mode: "FT8", time: "123456", fields: confirmedFields, confirmed: true
        )
        let autoMessage = await autoState.recoverConfirmedQRZIncomingReceipt(
            confirmedMatch, request: noKeyRequest, expectedProfileID: autoState.activeStationProfileID!
        )
        precondition(autoState.qsoRecords.count == 1 && autoState.qsoRecords[0]["APP_YAAM_QRZ_VERIFIED_PRESENT"] == "Y")
        precondition(autoState.qsoRecords[0]["FREQ"] == "14.074" && autoState.qsoRecords[0]["RST_SENT"] == "-12",
                     "QRZ recovery must retain the source QSO's actual details")
        precondition(Set(autoState.persistedJobs.map(\.provider)) == [.lotw, .eqsl, .clubLog],
                     "An auto-recovered confirmed QRZ QSO queues the other configured destinations without a QRZ duplicate")
        precondition(autoMessage.contains("QRZ already has this QSO"))

        let localState = AppState()
        var local = QSORecordModel(index: 1, fields: [
            "CALL": "W1AW", "QSO_DATE": "20261020", "TIME_ON": "123420",
            "BAND": "20M", "MODE": "FT8", "FREQ": "14.074", "STATION_CALLSIGN": "EP2AES"
        ])
        local.isConfirmed = true
        localState.qsoRecords = [local]
        let linkedLocal = try localState.saveConfirmedLocalQRZIncomingReceipt(
            local, request: noKeyRequest, expectedProfileID: localState.activeStationProfileID!
        )
        precondition(linkedLocal.id == local.id && localState.qsoRecords.count == 1)
        precondition(linkedLocal["FREQ"] == "14.074" && linkedLocal["TIME_ON"] == "123420")
        precondition(Set(localState.persistedJobs.map(\.provider)) == [.lotw, .qrz, .eqsl, .clubLog],
                     "A confirmed local QSO missing from QRZ must queue QRZ and other destinations")

        let actualTimeState = AppState()
        var actual = local
        actual.fields["TIME_ON"] = "115500"
        actual.fields["QRZCOM_QSO_UPLOAD_STATUS"] = "Y"
        actual.fields["QRZLOG_QSL_RCVD"] = "Y"
        actualTimeState.qsoRecords = [actual]
        do {
            _ = try actualTimeState.saveConfirmedLocalQRZIncomingReceipt(
                actual, request: noKeyRequest, expectedProfileID: actualTimeState.activeStationProfileID!,
                useActualLocalTime: true
            )
            preconditionFailure("A previously sent QRZ record needs an independent absence check")
        } catch {}
        let actualSaved = try actualTimeState.saveConfirmedLocalQRZIncomingReceipt(
            actual, request: noKeyRequest, expectedProfileID: actualTimeState.activeStationProfileID!,
            useActualLocalTime: true, verifiedAbsentFromQRZ: true
        )
        precondition(actualSaved.id == actual.id && actualSaved["TIME_ON"] == "115500")
        precondition(actualSaved["APP_YAAM_PREVIOUS_QRZ_STATUS"].contains("QRZCOM_QSO_UPLOAD_STATUS"))
        precondition(actualSaved["QRZLOG_QSL_RCVD"].isEmpty && actualTimeState.persistedJobs.contains { $0.provider == .qrz })

        let ambiguousState = AppState()
        var second = actual
        second.id = UUID()
        ambiguousState.qsoRecords = [actual, second]
        do {
            _ = try ambiguousState.saveConfirmedLocalQRZIncomingReceipt(
                actual, request: noKeyRequest, expectedProfileID: ambiguousState.activeStationProfileID!,
                useActualLocalTime: true, verifiedAbsentFromQRZ: true
            )
            preconditionFailure("Multiple local contacts must remain for review")
        } catch {}
        precondition(ambiguousState.saveCount == 0)

        let reconcileState = AppState()
        var provisional = local
        provisional.fields["APP_YAAM_INCOMING_EVIDENCE"] = "Unique confirmed local QSO matching callsign and QSO date; actual UTC time and band copied from the station log with operator authorization"
        provisional.fields["APP_YAAM_INCOMING_REQUEST"] = noKeyRequest.recoveryKey
        provisional.fields["APP_YAAM_PREVIOUS_QRZ_STATUS"] = "{\"QRZLOG_QSL_RCVD\":\"Y\"}"
        reconcileState.qsoRecords = [provisional]
        reconcileState.qrzIncomingArchive.refresh([noKeyRequest])
        try reconcileState.reconcileUnverifiedLocalIncomingLinks()
        precondition(reconcileState.qsoRecords[0]["TIME_ON"] == "123420")
        precondition(reconcileState.qsoRecords[0]["APP_YAAM_INCOMING_REQUEST"].isEmpty)
        precondition(reconcileState.qsoRecords[0]["QRZLOG_QSL_RCVD"] == "Y")
        precondition(reconcileState.isUnverifiedLocalIncomingRequest(noKeyRequest))
        reconcileState.qsoRecords[0].fields["TIME_ON"] = "123500"
        precondition(!reconcileState.isUnverifiedLocalIncomingRequest(noKeyRequest),
                     "A corrected local QSO may be checked again")

        let unconfirmedState = AppState()
        var unconfirmed = local
        unconfirmed.isConfirmed = false
        unconfirmedState.qsoRecords = [unconfirmed]
        do {
            _ = try unconfirmedState.saveConfirmedLocalQRZIncomingReceipt(
                unconfirmed, request: noKeyRequest, expectedProfileID: unconfirmedState.activeStationProfileID!
            )
            preconditionFailure("An unconfirmed local QSO must not be submitted")
        } catch {}
        precondition(unconfirmedState.saveCount == 0 && unconfirmedState.qslQueueJobs.isEmpty)

        var review = IncomingContactReview()
        review.call = "W1AW"; review.date = "20261020"; review.time = "1234"; review.band = "20M"
        review.mode = "FT8"; review.station = "EP2AES"; review.evidence = "Notebook compared with operator reply"
        func rejects(_ work: () throws -> Void) {
            do { try work(); preconditionFailure("Expected rejection") } catch {}
        }
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        precondition(state.qsoRecords.isEmpty && state.saveCount == 0)
        review.verified = true
        state.isProcessingQSLQueue = true
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        state.isProcessingQSLQueue = false
        QSLSyncEngine.shared.isSyncing = true
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        QSLSyncEngine.shared.isSyncing = false
        ZeroClickCloudUploadDaemon.shared.isUploading = true
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        ZeroClickCloudUploadDaemon.shared.isUploading = false
        precondition(state.qsoRecords.isEmpty && state.qslQueueJobs.isEmpty)
        let saved = try state.saveIncomingReview(review, request: request)
        precondition(state.qsoRecords.count == 1 && state.saveCount == 1)
        precondition(Set(state.persistedJobs.map(\.provider)) == [.lotw, .qrz, .eqsl, .clubLog])
        precondition(state.qslQueueJobs.count == 4)
        precondition(state.incomingRecoveryRecord(request)?.id == saved.id)
        precondition(saved["TIME_ON"] == "1234" && saved["APP_YAAM_INCOMING_REQUEST"] == "42")
        precondition(saved["QSL_RCVD"].isEmpty && saved["LOTW_QSL_RCVD"].isEmpty && saved["RST_SENT"].isEmpty)
        for provider in [QSLProvider.lotw, .qrz, .eqsl, .clubLog] {
            let adif = QSLUploadStatus.uploadADIF(saved.fields, for: provider)
            precondition(!adif.contains("EVIDENCE") && !adif.contains(review.evidence), "Review notes stay local")
        }
        let replay = try state.saveIncomingReview(review, request: request)
        precondition(replay.id == saved.id && state.qsoRecords.count == 1)
        // Existing confirmation/upload evidence survives linking an exact local record.
        state.qsoRecords[0].fields["QRZ_QSL_RCVD"] = "Y"
        state.qsoRecords[0].fields["QRZCOM_QSO_UPLOAD_STATUS"] = "Y"
        let linked = try state.saveIncomingReview(review, request: request)
        precondition(linked["QRZ_QSL_RCVD"] == "Y" && linked["QRZCOM_QSO_UPLOAD_STATUS"] == "Y")
        review.mode = "SSB"
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        precondition(state.qsoRecords.count == 1, "A mismatched call/date candidate must not create another QSO implicitly")
        review.separateContact = true
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        let separateRequest = QRZIncomingConfirmation(callsign: "W1AW", qsoDate: "20261020", requestedAt: "", rawSummary: "", qsoID: "43")
        state.rejectSave = true
        let old = state.qsoRecords, headers = state.tableHeaders
        let oldJobs = state.qslQueueJobs
        rejects { _ = try state.saveIncomingReview(review, request: separateRequest) }
        precondition(state.qslQueueJobs == oldJobs)
        precondition(state.qsoRecords == old && state.tableHeaders == headers, "Save failure must roll back visible state")
        state.rejectSave = false
        _ = try state.saveIncomingReview(review, request: separateRequest)
        precondition(state.qsoRecords.count == 2)
        precondition(state.qslQueueJobs.count == 8)
        review.mode = "FT8"; review.separateContact = false
        let manual = QRZIncomingConfirmation(callsign: "W1AW", qsoDate: "", requestedAt: "", rawSummary: "Manual recovery", qsoID: "manual:1")
        _ = try state.saveIncomingReview(review, request: manual)
        precondition(state.incomingRecoveryRecord(manual)?.id == saved.id && state.incomingRecoveryRecord(request)?.id == saved.id)
        review.mode = "SSB"; review.separateContact = true
        state.isOwnStationLogOpen = false
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        state.isOwnStationLogOpen = true; review.station = "EP2AES/P"
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        review.station = "EP2AES"; review.call = "EP2AES"
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        review.call = "W1AW"
        state.qsoRecords.append(state.qsoRecords.last!)
        rejects { _ = try state.saveIncomingReview(review, request: request) }
        print("QRZ Incoming recovery regression passed: verification, candidates, duplicate replay, provenance, confirmation preservation, station checks and rollback")
    }
}
