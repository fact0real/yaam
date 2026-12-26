import Foundation

/// Periodically checks live Incoming while YAAM is running and its vault is unlocked.
@MainActor
enum QRZIncomingAutomaticScheduler {
    static let enabledKey = "qrzIncomingAutomatic.enabled"
    static let statusKey = "qrzIncomingAutomatic.status"
    static let resultsKey = "qrzIncomingAutomatic.results"
    static var manualRunning = false
    private static var task: Task<Void, Never>?
    private(set) static var isRunning = false
    private static var lastAttempt: Date?

    static func recordManualCompletion() {
        lastAttempt = Date()
        UserDefaults.standard.set("Manual check finished. The next automatic check is scheduled in 30 minutes.", forKey: statusKey)
    }

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func start(appState: AppState) {
        guard task == nil else { return }
        UserDefaults.standard.set("Automatic QRZ checks started.", forKey: statusKey)
        task = Task { @MainActor [weak appState] in
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                if let appState { await checkIfAvailable(appState: appState) }
                else { return }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    static func checkIfAvailable(appState: AppState) async {
        guard enabled else {
            UserDefaults.standard.set("Automatic QRZ checks are off.", forKey: statusKey)
            return
        }
        guard !isRunning else { return }
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < 1800 { return }
        func status(_ message: String) {
            UserDefaults.standard.set(message, forKey: statusKey)
        }
        guard !manualRunning, !QRZIncomingRequestGate.isProcessing else {
            status("Waiting for the current contact check to finish.")
            return
        }
        guard appState.isOwnStationLogOpen, let profileID = appState.activeStationProfileID else {
            status("Waiting for the active station's own log.")
            return
        }
        guard !appState.isIncomingRecoveryBusy, !appState.isFetchingQRZIncoming, !appState.isRejectingQRZIncoming else {
            status("Waiting for the current sync or QRZ action to finish.")
            return
        }
        guard CredentialVault.isVaultSessionUnlocked else {
            UserDefaults.standard.set("Unlock the credential vault to resume automatic checks.", forKey: statusKey)
            return
        }
        isRunning = true
        lastAttempt = Date()
        defer { isRunning = false }
        status("Refreshing QRZ Incoming…")
        guard await appState.refreshQRZIncomingRequestsForAutomation() else {
            lastAttempt = Date().addingTimeInterval(-1740)
            status("QRZ Incoming refresh failed. Retrying in one minute. \(appState.qrzIncomingStatus)")
            return
        }
        do { try appState.reconcileUnverifiedLocalIncomingLinks() }
        catch { status("Could not reconcile local records. Automatic processing stopped for this cycle."); return }
        let requests = appState.qrzIncomingRequests.filter {
            IncomingContactReview.isValidQSODate($0.qsoDate) &&
            QRZIncomingEmailEvidence.normalizedCall($0.callsign) != nil
        }
        let before = appState.qrzIncomingArchive.currentRequests.count
        var checked = 0
        var results: [String: String] = [:]
        UserDefaults.standard.set(results, forKey: resultsKey)
        for request in requests {
            guard enabled, !Task.isCancelled, !manualRunning, !appState.isFetchingQRZIncoming,
                  !appState.isRejectingQRZIncoming,
                  appState.activeStationProfileID == profileID, !appState.isIncomingRecoveryBusy else { break }
            status("Checking \(checked + 1) of \(requests.count) · \(request.callsign)")
            let result = await appState.processCurrentQRZIncomingRequest(request)
            results["\(request.callsign) · \(request.qsoDate)"] = result
            UserDefaults.standard.set(results, forKey: resultsKey)
            checked += 1
        }
        guard appState.activeStationProfileID == profileID else { status("Station changed. Check stopped."); return }
        guard await appState.refreshQRZIncomingRequestsForAutomation() else {
            status("Checked \(checked) requests. Final QRZ count could not be verified.")
            return
        }
        try? appState.reconcileUnverifiedLocalIncomingLinks()
        status("Checked \(checked) of \(requests.count). QRZ Incoming: \(before) → \(appState.qrzIncomingArchive.currentRequests.count).")
    }
}

